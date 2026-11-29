import Foundation

/// Single writer for one local file. Publish state only after its durable commit succeeds.
public actor EarnlySystem: PracticeSessionManaging, RewardManaging, ProfilePersisting {
    private let file: LocalStateFile
    private let questions: any QuestionProviding
    private let now: @Sendable () -> Date
    private let provenance: DataProvenance
    private var state: LocalState

    public init(
        fileURL: URL,
        questions: any QuestionProviding = ExamBank(),
        provenance: DataProvenance,
        now: @escaping @Sendable () -> Date = Date.init
    ) throws {
        let file = LocalStateFile(url: fileURL)
        var state = try file.load()
        // Approval is time-sensitive. Refresh it from the adapter after each launch.
        // .unavailable preserves the last known approval until the adapter checks it.
        if state.lifecycle.authorization == .approved {
            state.lifecycle.authorization = .unavailable
            awaitingAuthorizationRefresh = true
        }
        self.file = file
        self.questions = questions
        self.provenance = provenance
        self.now = now
        self.state = state
    }

    private var awaitingAuthorizationRefresh = false

    public func dashboard() -> DashboardSnapshot {
        let lifecycle = state.lifecycle
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now())
        let rewards = state.ledger.newestFirst
        let completed = state.sessions.values.compactMap(\.completedAt)
        let studyDays = Set(completed.map { calendar.startOfDay(for: $0) })
        var streak = 0
        var day = studyDays.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today)
        while let current = day, studyDays.contains(current) {
            streak += 1
            day = calendar.date(byAdding: .day, value: -1, to: current)
        }
        let active: UsageCycle?
        if case let .available(cycle) = lifecycle.displayState { active = cycle } else { active = nil }
        let exams = Set(state.sessions.values.flatMap { $0.questions.map(\.exam) })
        let performance = exams.sorted { $0.bankCode < $1.bankCode }.flatMap { exam in
            practiceHistory(for: exam).performance(exam: exam)
        }

        return DashboardSnapshot(
            authorization: lifecycle.authorization,
            restriction: lifecycle.displayState,
            policy: state.policy,
            selection: lifecycle.needsSelectionRefresh ? nil : state.selection,
            studyProfile: state.profile,
            activeSession: state.incompleteSession ?? lifecycle.stage.activeSessionID.flatMap { state.sessions[$0] },
            earnedMinutes: .available(state.ledger.totalEarnedMinutes, provenance: provenance),
            mostRecentThresholdMinutes: lifecycle.lastThreshold.map {
                .available($0.thresholdMinutes, provenance: provenance)
            } ?? .unavailable,
            remainingMinutes: .unavailable,
            provenance: provenance,
            monitoringGeneration: lifecycle.stage.cycle,
            bankedSeconds: state.bankedMinutes * 60,
            activeAllowanceSeconds: active.map { $0.thresholdMinutes * 60 },
            pendingActivationSeconds: (state.reservation?.thresholdMinutes ?? 0) * 60,
            lifetimeAllocatedSeconds: state.ledger.totalAllocatedMinutes * 60,
            confirmedEarnedUsageSeconds: state.ledger.totalVerifiedMinutes * 60,
            lifetimeEarnedSeconds: state.ledger.totalEarnedMinutes * 60,
            earnedTodaySeconds: rewards.lazy.filter { calendar.isDate($0.earnedAt, inSameDayAs: today) }
                .reduce(0) { $0 + $1.earnedSeconds },
            totalQuestionsAnswered: state.sessions.values.reduce(0) { $0 + $1.answeredQuestions },
            correctAnswers: state.sessions.values.reduce(0) { $0 + $1.correctAnswers },
            completedSessions: completed.count,
            studyStreakDays: streak,
            canStartPractice: state.incompleteSession == nil && (try? practiceQuestions(policy: state.policy)) != nil,
            canResumePractice: state.incompleteSession != nil,
            recentRewards: Array(rewards.prefix(20)),
            satPerformance: performance.compactMap { row in
                guard row.exam == .sat, let domain = SATDomain(rawValue: row.domain) else { return nil }
                return .init(domain: domain, skill: row.skill, answered: row.answered, correct: row.correct)
            },
            examPerformance: performance,
            satConsentEnabled: state.satConsentID != nil,
            restrictionStatus: dashboardRestrictionStatus()
        )
    }

    private func dashboardRestrictionStatus() -> DashboardRestrictionStatus {
        if !state.policy.isEnabled { return .paused }
        switch state.lifecycle.displayState {
        case .authorizationUnavailable(.unavailable): return .unavailable
        case .authorizationUnavailable: return .authorizationRequired
        case .selectionRequired: return .unavailable
        case .unconfigured: return state.lifecycle.authorization == .approved ? .unavailable : .authorizationRequired
        case .available: return .monitoring
        case .restricted, .practiceInProgress: return state.bankedMinutes > 0 ? .activatingEarnedTime : .restricted
        case .rewardPending: return .activatingEarnedTime
        case .applyingShield, .configuring: return state.reservation == nil ? .unavailable : .activatingEarnedTime
        case .failed: return .unavailable
        }
    }

    public func studyProfile() -> StudyProfile { state.profile }
    public func rewardLedger() -> RewardLedger { state.ledger }
    public func currentCycle() -> UsageCycle? { state.lifecycle.stage.cycle }

    func isAwaitingAuthorizationRefresh() -> Bool { awaitingAuthorizationRefresh }
    func needsSelectionRefresh() -> Bool { state.lifecycle.needsSelectionRefresh }

    func renewUnreleasedAllowance(_ registration: MonitoringRegistration) throws -> Bool {
        guard let cycle = state.lifecycle.stage.cycle, cycle.id == registration.cycleID,
              !registration.releaseRequested, state.lifecycle.authorization == .approved,
              !state.lifecycle.needsSelectionRefresh else { return false }
        switch state.lifecycle.stage {
        case .installing, .releasing: break
        default: return false
        }
        var next = state
        next.lifecycle.stage = .installing(cycle.renewed())
        next.lifecycle.failure = nil
        try commit(next)
        return true
    }

    /// Called after the restriction is restored. A potentially exposed allowance is closed
    /// without a usage receipt. Its allocation cannot be issued a second time.
    func closeInterruptedAllowance(cycleID: UUID) throws {
        guard let cycle = state.lifecycle.stage.cycle, cycle.id == cycleID,
              state.policy.isEnabled, state.lifecycle.authorization == .approved,
              !state.lifecycle.needsSelectionRefresh else { return }
        var next = state
        switch state.lifecycle.stage {
        case .installing, .releasing:
            try next.ledger.allocate(cycle, at: now(), confirmed: false)
        case .available:
            break
        default: return
        }
        next.lifecycle.stage = .restricted(cycle)
        next.lifecycle.unverifiedClosure = cycle.id
        next.lifecycle.failure = nil
        next.lifecycle.needsShieldReconciliation = false
        try commit(next)
    }

    func allowanceMayHaveOpened(cycleID: UUID) -> Bool {
        switch state.lifecycle.stage {
        case let .available(cycle), let .releasing(cycle): return cycle.id == cycleID
        default: return false
        }
    }

    func isAwaitingAccessRelease(cycleID: UUID) -> Bool {
        guard case let .releasing(cycle) = state.lifecycle.stage else { return false }
        return cycle.id == cycleID
    }
    public func pendingOperation() -> RestrictionOperation? { state.lifecycle.operation(selection: state.selection) }

    public func saveStudyProfile(_ profile: StudyProfile) throws {
        if state.lifecycle.stage.cycle != nil, profile != state.profile {
            _ = try practiceQuestions(policy: state.policy, profile: profile)
        }
        var next = state
        next.profile = profile
        try commit(next)
    }

    /// Set the user's preferred initial duration before any activities are configured.
    func setUnconfiguredAllowance(_ allowance: InitialAllowance) throws {
        guard state.lifecycle.stage.cycle == nil else { throw LifecycleError.configurationLocked }
        var next = state
        next.policy = try ScreenTimePolicy(
            initialAllowance: allowance, requiredQuestions: state.policy.requiredQuestions,
            rewardedMinutes: state.policy.rewardedMinutes, isEnabled: state.policy.isEnabled
        )
        try commit(next)
    }

    /// Configure a fresh initial allowance. Reset the previous configuration before replacing it.
    @discardableResult
    public func configure(policy: ScreenTimePolicy, selection: ActivitySelection) throws -> UsageCycle {
        try requireAuthorization()
        guard policy.isEnabled else { throw LifecycleError.disabledPolicy }
        guard selection.isValid else { throw LifecycleError.invalidSelection }
        try validatePractice(policy: policy)
        var next = state
        let cycle: UsageCycle
        switch state.lifecycle.stage {
        case .unconfigured:
            cycle = UsageCycle(id: UUID(), thresholdMinutes: policy.initialAllowance.rawValue, rewardSessionID: nil)
            next.lifecycle.stage = .installing(cycle)
        case .pausedReward:
            if let reserved = next.ledger.reserve(upTo: min(policy.rewardedMinutes, 23 * 60)) {
                cycle = reserved
                next.lifecycle.stage = .installing(cycle)
            } else {
                cycle = UsageCycle(id: UUID(), thresholdMinutes: policy.initialAllowance.rawValue, rewardSessionID: nil)
                next.lifecycle.stage = .installing(cycle)
            }
            next.lifecycle.needsShieldReconciliation = cycle.rewardSessionID != nil
        default:
            throw LifecycleError.configurationLocked
        }
        next.policy = policy
        next.selection = selection
        try commit(next)
        return cycle
    }

    /// Validate before starting platform cleanup under the coordinator's serialization.
    public func checkConfigurationReset() throws {
        switch state.lifecycle.stage {
        case .pending, .pausedReward: throw LifecycleError.configurationLocked
        default: break
        }
        switch state.lifecycle.stage {
        case let .installing(cycle), let .releasing(cycle):
            guard cycle.rewardSessionID == nil else { throw LifecycleError.configurationLocked }
        default: break
        }
    }

    /// Call after stopping monitoring and clearing the Earnly-owned store. History survives.
    /// Earned rewards in flight are preserved until activated.
    public func resetConfiguration(policy: ScreenTimePolicy? = nil) throws {
        try checkConfigurationReset()
        var next = state
        next.lifecycle.stage = .unconfigured
        next.lifecycle.failure = nil
        next.lifecycle.needsSelectionRefresh = false
        next.lifecycle.needsShieldReconciliation = false
        next.selection = nil
        if let policy { next.policy = policy }
        try commit(next)
    }

    func adoptReplacement(policy: ScreenTimePolicy, selection: ActivitySelection, cycleID: UUID) throws {
        if state.lifecycle.stage.cycle?.id == cycleID { return }
        var next = state
        next.policy = policy
        next.selection = selection
        next.lifecycle.stage = .installing(UsageCycle(id: cycleID, thresholdMinutes: policy.initialAllowance.rawValue,
                                                     rewardSessionID: nil))
        next.lifecycle.failure = nil
        next.lifecycle.needsSelectionRefresh = false
        next.lifecycle.needsShieldReconciliation = false
        try commit(next)
    }

    /// If a released generation is retired, account for any threshold already committed by
    /// the extension. An uncertain release cannot safely be returned to the bank.
    func reconcileRetiredRegistration(_ registration: MonitoringRegistration?) throws {
        var next = state
        try closeRetiredRegistration(registration, in: &next)
        try commit(next)
    }

    private func closeRetiredRegistration(_ registration: MonitoringRegistration?, in next: inout LocalState) throws {
        guard let registration, let cycle = next.lifecycle.stage.cycle, cycle.id == registration.cycleID else { return }
        if case .releasing = next.lifecycle.stage, registration.releaseRequested {
            // A recorded intent can survive a crash after clearing the store. Commit the
            // allocation conservatively even if the platform did not confirm the release.
            try next.ledger.allocate(cycle, at: now(), confirmed: registration.releaseConfirmed)
            next.lifecycle.stage = .available(cycle)
            next.lifecycle.failure = .monitoringInterrupted
        }
        if case .available = next.lifecycle.stage,
           let threshold = registration.threshold,
           registration.releaseConfirmed {
            try next.ledger.recordThreshold(cycle, at: threshold.reachedAt)
            next.lifecycle.lastThreshold = cycle
            next.lifecycle.stage = .shielding(cycle)
            next.lifecycle.failure = nil
        }
    }

    /// Persist an explicit user disablement. History and unallocated credit survive.
    func pauseScreenTime(retiring registration: MonitoringRegistration? = nil) throws {
        var next = state
        try closeRetiredRegistration(registration, in: &next)
        switch next.lifecycle.stage {
        case let .pending(_, sessionID), let .pausedReward(sessionID):
            next.lifecycle.stage = .pausedReward(sessionID: sessionID)
        case let .installing(cycle), let .releasing(cycle):
            // This credit was not exposed. Drop the reservation, returning the slices to
            // the bank. Keep the legacy resume-on-enable behavior for a whole reward.
            if let id = cycle.rewardSessionID, next.ledger.transactions[id]?.committedMinutes == 0 {
                next.lifecycle.stage = .pausedReward(sessionID: id)
            } else {
                next.lifecycle.stage = .unconfigured
            }
        default:
            next.lifecycle.stage = .unconfigured
        }
        next.policy = try ScreenTimePolicy(
            initialAllowance: state.policy.initialAllowance, requiredQuestions: state.policy.requiredQuestions,
            rewardedMinutes: state.policy.rewardedMinutes, isEnabled: false
        )
        next.selection = nil
        next.lifecycle.failure = nil
        next.lifecycle.needsSelectionRefresh = false
        next.lifecycle.needsShieldReconciliation = false
        try commit(next)
    }

    /// Rebind a suspended lifecycle and prepare to reapply any previously required shield.
    public func replaceRevokedSelection(_ selection: ActivitySelection) throws {
        guard state.lifecycle.authorization == .approved else {
            throw LifecycleError.authorizationRequired(state.lifecycle.authorization)
        }
        guard selection.isValid else { throw LifecycleError.invalidSelection }
        guard state.lifecycle.needsSelectionRefresh, let old = state.lifecycle.stage.cycle else {
            throw LifecycleError.invalidTransition
        }
        let cycle = old.renewed()
        var next = state
        switch state.lifecycle.stage {
        case .installing, .releasing:
            next.lifecycle.stage = .installing(cycle)
            next.lifecycle.needsShieldReconciliation = cycle.rewardSessionID != nil
        case .available:
            // The old tokens and usage window are gone. Restore restrictions against
            // the new selection and preserve the prior debit without marking usage.
            next.lifecycle.stage = .restricted(cycle)
            next.lifecycle.unverifiedClosure = cycle.id
            next.lifecycle.needsShieldReconciliation = true
        case .shielding:
            next.lifecycle.stage = .shielding(cycle)
        case .restricted:
            next.lifecycle.stage = .restricted(cycle)
            next.lifecycle.needsShieldReconciliation = true
        case let .practicing(_, sessionID):
            next.lifecycle.stage = .practicing(cycle, sessionID: sessionID)
            next.lifecycle.needsShieldReconciliation = true
        case let .pending(_, sessionID):
            next.lifecycle.stage = .pending(cycle, sessionID: sessionID)
            next.lifecycle.needsShieldReconciliation = true
        case .unconfigured, .pausedReward:
            throw LifecycleError.invalidTransition
        }
        if next.lifecycle.unverifiedClosure == old.id { next.lifecycle.unverifiedClosure = cycle.id }
        next.selection = selection
        next.lifecycle.failure = nil
        next.lifecycle.needsSelectionRefresh = false
        try commit(next)
    }

    public func retryPendingOperation() throws {
        guard let cycle = state.lifecycle.stage.cycle, state.lifecycle.failure != nil else {
            throw LifecycleError.invalidTransition
        }
        try handle(.retry(cycleID: cycle.id))
    }

    public func handle(_ event: RestrictionEvent) throws {
        try handle(event, at: now())
    }

    public func receiveThreshold(_ event: UsageThresholdEvent) throws {
        try handle(.thresholdReached(cycleID: event.cycleID), at: event.reachedAt)
    }

    private func handle(_ event: RestrictionEvent, at date: Date) throws {
        // A new AuthorizationCenter starts at notDetermined, even for an approved installation.
        // Wait for the refresh outcome before invalidating the selection or threshold receipt.
        if awaitingAuthorizationRefresh, event == .authorizationChanged(.notDetermined) { return }
        var next = state
        if case let .authorizationChanged(status) = event, awaitingAuthorizationRefresh,
           status != .approved && status != .unavailable {
            next.lifecycle.authorization = .approved
        }
        // Keep the approved value on disk during transient refresh failures. After a relaunch
        // it is needed to detect an actual revocation and invalidate old selection IDs.
        if event == .authorizationChanged(.unavailable) {
            if state.lifecycle.authorization == .approved {
                state.lifecycle.authorization = .unavailable
                awaitingAuthorizationRefresh = true
                return
            }
            if awaitingAuthorizationRefresh { return }
        }
        try next.lifecycle.handle(event, ledger: &next.ledger, now: date)
        if case let .shieldApplied(id) = event, case .pending = next.lifecycle.stage,
           next.lifecycle.stage.cycle?.id == id {
            reserveBank(in: &next)
        }
        try commit(next)
        if case .authorizationChanged = event { awaitingAuthorizationRefresh = false }
    }

    func validatePractice(policy: ScreenTimePolicy) throws {
        _ = try practiceQuestions(policy: policy)
    }

    private func practiceQuestions(policy: ScreenTimePolicy, profile: StudyProfile? = nil) throws -> [EarnlyQuestion] {
        let required = policy.requiredQuestions
        let profile = profile ?? state.profile
        let selected: [EarnlyQuestion]
        if let bank = questions as? ExamBank {
            let pools = bank.practicePools(for: profile)
            let smallest = pools.map { $0.questions.count }.min() ?? 0
            guard smallest >= required else {
                throw PracticeError.insufficientQuestions(required: required, available: smallest)
            }
            let next = pools.min { practiceOrder($0.exam) < practiceOrder($1.exam) }
            selected = Array((next?.questions ?? []).prefix(required))
        } else {
            selected = Array(try questions.questions(for: profile, count: required).prefix(required))
        }
        guard selected.count == required else {
            throw PracticeError.insufficientQuestions(required: required, available: selected.count)
        }
        guard Set(selected.map(\.id)).count == selected.count, selected.allSatisfy(\.isValid) else {
            throw PracticeError.invalidQuestionSet
        }
        return selected
    }

    private func practiceOrder(_ exam: ExamType) -> (Date, Int, String) {
        let sessions = state.sessions.values.filter { $0.questions.contains { $0.exam == exam } }
        return (sessions.map(\.startedAt).max() ?? .distantPast, sessions.count, exam.bankCode)
    }

    private func practiceHistory(for exam: ExamType) -> PracticeHistory {
        PracticeHistory(sessions: Array(state.sessions.values), exam: exam)
    }

    public func setSATConsent(_ enabled: Bool) throws {
        guard enabled != (state.satConsentID != nil) else { return }
        var next = state
        next.satConsentID = enabled ? UUID() : nil
        next.satCandidates = nil
        try commit(next)
    }

    public func satGenerationPlan() -> SATGenerationPlan? {
        guard let consentID = state.satConsentID,
              state.profile.exams.isEmpty || state.profile.exams.contains(.sat),
              (state.satCandidates?.count ?? 0) < 3 else { return nil }
        return .init(consentID: consentID, recipes: practiceHistory(for: .sat).recipeTargets(preferred: state.profile.preferredDifficulty))
    }

    @discardableResult
    public func cacheSATCandidates(_ candidates: [SATMathCandidate], for plan: SATGenerationPlan) throws -> Int {
        guard state.satConsentID == plan.consentID, candidates.count == plan.recipes.count,
              Set(candidates.map(\.recipe)) == Set(plan.recipes),
              candidates.allSatisfy({ $0.validatedQuestion != nil }) else { return 0 }
        var next = state
        var cached = state.satCandidates ?? []
        var stems = Set(state.sessions.values.flatMap(\.questions).map(\.stem))
        stems.formUnion(cached.compactMap { $0.validatedQuestion?.stem })
        let initialCount = cached.count
        for candidate in candidates where cached.count < 9 && plan.recipes.contains(candidate.recipe) {
            guard let item = candidate.validatedQuestion, stems.insert(item.stem).inserted else { continue }
            cached.append(candidate)
        }
        guard cached.count > initialCount else { return 0 }
        next.satCandidates = cached
        try commit(next)
        return cached.count - initialCount
    }

    public func resumePractice() -> PracticeSession? { state.incompleteSession }

    public func startPractice() throws -> PracticeSession {
        if let session = state.incompleteSession { return session }
        let local = try practiceQuestions(policy: state.policy)
        let selected: [EarnlyQuestion]
        if let bank = questions as? ExamBank, let exam = local.first?.exam,
           let pool = bank.practicePools(for: state.profile).first(where: { $0.exam == exam })?.questions {
            let satSelected = state.profile.exams.isEmpty || state.profile.exams.contains(.sat)
            let cached = exam == .sat && satSelected && state.satConsentID != nil
                ? (state.satCandidates ?? []).compactMap(\.validatedQuestion) : []
            selected = practiceHistory(for: exam).select(from: pool, cached: cached, count: state.policy.requiredQuestions,
                                                         preferred: state.profile.preferredDifficulty)
        } else {
            selected = local
        }
        let session = try PracticeSession(id: UUID(), startedAt: now(), questions: selected, policy: state.policy)
        var next = state
        next.sessions[session.id] = session
        next.practiceSessionID = session.id
        next.satCandidates?.removeAll { candidate in selected.contains { $0.id == candidate.validatedQuestion?.id } }
        if case let .restricted(cycle) = state.lifecycle.stage {
            next.lifecycle.stage = .practicing(cycle, sessionID: session.id)
        }
        try commit(next)
        return session
    }

    public func session(id: UUID) throws -> PracticeSession {
        guard let session = state.sessions[id] else { throw PracticeError.unknownSession }
        return session
    }

    public func submitAnswer(sessionID: UUID, questionID: String, answerID: String) throws -> PracticeSession {
        try submitAnswer(sessionID: sessionID, questionID: questionID, answerID: answerID, responseSeconds: nil)
    }

    public func submitAnswer(sessionID: UUID, questionID: String, answerID: String, responseSeconds: TimeInterval?) throws -> PracticeSession {
        var session = try session(id: sessionID)
        if session.isComplete {
            try session.submit(questionID: questionID, answerID: answerID, at: now())
            return session
        }
        guard state.incompleteSession?.id == sessionID else { throw LifecycleError.invalidTransition }
        let submittedAt = max(session.attempts.last?.submittedAt ?? session.startedAt, now())
        try session.submit(questionID: questionID, answerID: answerID, at: submittedAt, responseSeconds: responseSeconds)
        var next = state
        next.sessions[sessionID] = session
        if session.isComplete {
            _ = try recordCredit(for: session, in: &next)
            next.practiceSessionID = nil
            if case let .practicing(cycle, _) = state.lifecycle.stage {
                next.lifecycle.stage = .pending(cycle, sessionID: sessionID)
            }
        }
        try commit(next)
        return session
    }

    public func grantReward(for sessionID: UUID) throws -> RewardTransaction {
        let session = try session(id: sessionID)
        var next = state
        let credit = try recordCredit(for: session, in: &next)
        reserveBank(in: &next)
        try commit(next)
        return credit
    }

    func reserveBankIfRestricted() throws {
        var next = state
        reserveBank(in: &next)
        try commit(next)
    }

    private func reserveBank(in next: inout LocalState) {
        guard next.policy.isEnabled, next.lifecycle.authorization == .approved,
              !next.lifecycle.needsSelectionRefresh, !next.lifecycle.needsShieldReconciliation,
              next.lifecycle.failure == nil else { return }
        switch next.lifecycle.stage {
        case .restricted, .practicing, .pending:
            // Keep the active usage threshold within the one-shot monitoring window,
            // leaving the rest of a larger reward in the ledger.
            if let cycle = next.ledger.reserve(upTo: min(next.policy.rewardedMinutes, 23 * 60)) {
                next.lifecycle.stage = .installing(cycle)
            }
        default: break
        }
    }

    private func recordCredit(for session: PracticeSession, in next: inout LocalState) throws -> RewardTransaction {
        if let credit = next.ledger.transactions[session.id] { return credit }
        guard let completedAt = session.completedAt else { throw PracticeError.incompleteSession }
        guard session.rewardMinutes <= Int.max / 60 - next.ledger.totalEarnedMinutes else {
            throw RewardError.ledgerCapacityExceeded
        }
        let credit = RewardTransaction(sessionID: session.id, earnedMinutes: session.rewardMinutes, earnedAt: completedAt)
        next.ledger.transactions[session.id] = credit
        return credit
    }

    #if DEBUG
    func resetDevelopmentData() throws {
        let empty = LocalState()
        try file.save(empty)
        state = empty
        awaitingAuthorizationRefresh = false
    }
    #endif

    private func requireAuthorization() throws {
        let authorization = state.lifecycle.authorization
        guard authorization == .approved else { throw LifecycleError.authorizationRequired(authorization) }
        guard !state.lifecycle.needsSelectionRefresh, !state.lifecycle.needsShieldReconciliation else {
            throw LifecycleError.invalidTransition
        }
    }

    private func commit(_ proposed: LocalState) throws {
        var next = proposed
        if next.lifecycle.unverifiedClosure != next.lifecycle.stage.cycle?.id {
            next.lifecycle.unverifiedClosure = nil
        }
        guard next != state else { return }
        var durable = next
        if awaitingAuthorizationRefresh, next.lifecycle.authorization == .unavailable {
            durable.lifecycle.authorization = .approved
        }
        guard durable.isValid else { throw PersistenceError.invalidState }
        try file.save(durable)
        state = next
    }
}
