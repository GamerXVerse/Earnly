import EarnlySystems
import Foundation

/// Bank values supplied by the systems analytics.
struct DashboardBankFacts: Equatable {
    /// Available, unallocated credit. Must exclude minutes already allocated to the active allowance.
    var bankedSeconds: Int
    /// Consecutive qualifying study days, computed by the systems analytics.
    var studyStreakDays: Int?
}

/// Capability of the service supplying the snapshot.
struct DashboardCapabilities: Equatable {
    var proactivePractice: Bool = false
    static let current = DashboardCapabilities()
}

/// Pure mapping from authoritative service state to `DashboardViewState`.
///
/// Restriction and activation status are taken from `DashboardPresentation` (already covered by
/// tests) and never from a completed session alone. Nothing here mutates the bank.
enum DashboardViewStateAdapter {

    static func make(
        from snapshot: ServiceSnapshot?,
        bank: DashboardBankFacts? = nil,
        capabilities: DashboardCapabilities = .current,
        loadFailure: ServiceFailure? = nil,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> DashboardViewState {
        let presentation = DashboardPresentation.make(from: snapshot)
        let policy = snapshot?.policy ?? .standard
        let rewardSeconds = policy.rewardMinutes * 60

        var state = DashboardViewState(
            requiredQuestions: policy.requiredQuestions, rewardSeconds: rewardSeconds,
            canStartPractice: false, canResumePractice: false,
            restrictionStatus: .checking, isSimulated: snapshot?.provenance == .simulated)

        // MARK: Status
        state.restrictionStatus = status(for: presentation.state)
        // Plain allowance-active copy lives in the allowance/status row, so it needs no notice.
        if presentation.state != .allowanceActive {
            state.statusTitle = presentation.title == "Loading" ? nil : presentation.title
            state.statusDetail = presentation.detail.isEmpty ? nil : presentation.detail
        }
        switch presentation.tone {
        case .neutral: state.statusTone = .neutral
        case .success: state.statusTone = .success
        case .warning: state.statusTone = .warning
        }
        if let primary = presentation.primary, let remedy = remedy(for: primary.action) {
            state.remedialAction = (remedy, primary.title)
        }
        if loadFailure != nil, state.restrictionStatus == .checking {
            state.restrictionStatus = .monitoringUnavailable
            state.statusDetail = loadFailure?.userMessage
        }

        guard let snapshot else { return state }

        if let dashboard = snapshot.productionDashboard {
            applyProduction(&state, dashboard: dashboard, snapshot: snapshot, capabilities: capabilities)
            return state
        }

        // Legacy presentation fixtures retain their supplied values.
        // MARK: Allowance (configured duration is never presented as remaining time)
        if state.restrictionStatus == .unlockedMonitoring {
            let minutes = snapshot.releasedRewardMinutes ?? policy.allowanceMinutes
            state.activeAllowanceSeconds = minutes * 60
            state.remainingAllowanceSeconds = snapshot.remainingMinutes.map { $0 * 60 }
        }
        if let reward = snapshot.pendingReward {
            state.pendingActivationSeconds = reward.minutes * 60
        } else if presentation.state == .recordingReward, let session = snapshot.activeSession {
            state.pendingActivationSeconds = session.rewardMinutes * 60
        }

        // MARK: Bank (supplied by systems; nil means not connected)
        state.bankedSeconds = bank.map { max(0, $0.bankedSeconds) }
        state.studyStreakDays = bank?.studyStreakDays

        // MARK: History. Simple sums over the supplied ledger records.
        let history = snapshot.rewardHistory
        if snapshot.earnedMinutes != nil || !history.isEmpty {
            let ledgerMinutes = snapshot.earnedMinutes ?? history.map(\.minutes).reduce(0, +)
            state.lifetimeEarnedSeconds = ledgerMinutes * 60
            state.earnedTodaySeconds = history.filter { calendar.isDate($0.earnedAt, inSameDayAs: now) }
                .map(\.minutes).reduce(0, +) * 60
            let answered = history.map(\.total).reduce(0, +)
            let correct = history.map(\.correct).reduce(0, +)
            state.totalQuestionsAnswered = answered
            state.correctAnswers = correct
            state.accuracy = answered > 0 ? Double(correct) / Double(answered) : nil
            state.completedSessions = history.count
            state.recentRewards = history.sorted { $0.earnedAt > $1.earnedAt }.map {
                .init(id: $0.id, earnedAt: $0.earnedAt, rewardSeconds: $0.minutes * 60, correct: $0.correct, total: $0.total)
            }
        }

        // MARK: Practice
        if let session = snapshot.activeSession, !session.isComplete {
            state.sessionProgress = .init(answered: session.answeredCount, total: session.total)
        }
        applyPracticeAvailability(&state, snapshot: snapshot, presentation: presentation, capabilities: capabilities)
        return state
    }

    private static func applyProduction(
        _ state: inout DashboardViewState, dashboard: DashboardSnapshot, snapshot: ServiceSnapshot,
        capabilities: DashboardCapabilities
    ) {
        state.bankedSeconds = dashboard.bankedSeconds
        state.studyStreakDays = dashboard.studyStreakDays
        state.activeAllowanceSeconds = dashboard.activeAllowanceSeconds
        state.remainingAllowanceSeconds = dashboard.remainingAllowanceSeconds
        state.pendingActivationSeconds = dashboard.pendingActivationSeconds > 0 ? dashboard.pendingActivationSeconds : nil
        state.lifetimeEarnedSeconds = dashboard.lifetimeEarnedSeconds
        state.earnedTodaySeconds = dashboard.earnedTodaySeconds
        state.totalQuestionsAnswered = dashboard.totalQuestionsAnswered
        state.correctAnswers = dashboard.correctAnswers
        state.accuracy = dashboard.accuracy
        state.completedSessions = dashboard.completedSessions
        state.requiredQuestions = dashboard.requiredQuestions
        state.rewardSeconds = dashboard.rewardSeconds
        state.recentRewards = snapshot.rewardHistory.map { entry in
            .init(id: entry.id, earnedAt: entry.earnedAt, rewardSeconds: entry.minutes * 60,
                  correct: entry.correct, total: entry.total)
        }

        switch dashboard.restrictionStatus {
        case .monitoring:
            state.restrictionStatus = .unlockedMonitoring
            state.statusTitle = nil
            state.statusDetail = nil
        case .restricted:
            state.restrictionStatus = .restricted
        case .activatingEarnedTime:
            state.restrictionStatus = .activatingEarnedTime
            state.statusTitle = "Using banked time"
            state.statusDetail = "Earnly is activating an allowance from your bank."
            if dashboard.pendingActivationSeconds == 0, dashboard.bankedSeconds > 0 {
                state.statusDetail = "Use time from your bank to restore access."
                state.remedialAction = (.retry, "Use banked time")
            }
        case .paused:
            if snapshot.stage != .failed(.cleanupPending) {
                state.restrictionStatus = .monitoringPaused
            }
        case .authorizationRequired:
            state.restrictionStatus = .authorizationRequired
        case .unavailable:
            switch snapshot.stage {
            case .configuring, .applyingShield: state.restrictionStatus = .settingUp
            case .unconfigured, .selectionRequired: state.restrictionStatus = .monitoringPaused
            default: state.restrictionStatus = .monitoringUnavailable
            }
            if snapshot.stage == .failed(.monitoringInterrupted), dashboard.bankedSeconds > 0 {
                state.statusDetail = "Earnly couldn't resume the previous allowance. You can use available banked time."
                state.remedialAction = (.retry, "Use banked time")
            }
        }

        state.canResumePractice = dashboard.canResumePractice
        state.canStartPractice = capabilities.proactivePractice && dashboard.canStartPractice
        if let session = dashboard.activeSession, dashboard.canResumePractice {
            state.sessionProgress = .init(answered: session.answeredQuestions, total: session.requiredQuestions)
            state.requiredQuestions = session.requiredQuestions
            state.rewardSeconds = session.rewardMinutes * 60
        }
        if !state.canStartPractice && !state.canResumePractice {
            state.practiceUnavailableReason = "Choose exams with enough questions for a full practice session."
        }
    }

    // MARK: Mapping

    private static func status(for state: DashboardPresentation.State) -> DashboardViewState.RestrictionStatus {
        switch state {
        case .loading: return .checking
        case .authorizationRequired, .authorizationRecovery: return .authorizationRequired
        case .selectionRequired: return .monitoringPaused
        case .monitoringPending, .applyingRestriction: return .settingUp
        case .monitoringFailed, .restrictionFailed: return .monitoringUnavailable
        case .allowanceActive, .rewardEarned: return .unlockedMonitoring
        case .restricted, .practiceInProgress: return .restricted
        case .recordingReward, .restoringAccess, .releaseFailed: return .activatingEarnedTime
        }
    }

    private static func remedy(for action: DashboardPresentation.Action) -> DashboardViewState.RemedialAction? {
        switch action {
        case .allowAccess: return .allowAccess
        case .reviewAccess: return .reviewAccess
        case .chooseApps: return .chooseApps
        case .reviewMonitoring: return .reviewMonitoring
        case .retryOperation, .retryRelease: return .retry
        case .startPractice, .resumePractice: return nil
        }
    }

    private static func applyPracticeAvailability(
        _ state: inout DashboardViewState, snapshot: ServiceSnapshot,
        presentation: DashboardPresentation, capabilities: DashboardCapabilities
    ) {
        let session = snapshot.activeSession
        let hasOpenSession = session.map { !$0.isComplete } ?? false

        switch presentation.state {
        case .practiceInProgress:
            state.canResumePractice = true
        case .restricted:
            state.canStartPractice = true
        case .allowanceActive, .rewardEarned:
            if capabilities.proactivePractice {
                state.canResumePractice = hasOpenSession
                state.canStartPractice = !hasOpenSession
            } else {
                state.practiceUnavailableReason = "Practice opens when your allowance is used up."
            }
        case .authorizationRequired, .authorizationRecovery, .selectionRequired, .monitoringPending,
             .monitoringFailed, .applyingRestriction, .restrictionFailed:
            state.practiceUnavailableReason = "Set up Screen Time monitoring to start practice."
        case .recordingReward, .restoringAccess, .releaseFailed:
            state.practiceUnavailableReason = "Your last session is still being recorded."
        case .loading:
            break
        }
    }
}

extension AppModel {
    var dashboardBankFacts: DashboardBankFacts? {
        snapshot?.productionDashboard.map {
            .init(bankedSeconds: $0.bankedSeconds, studyStreakDays: $0.studyStreakDays)
        }
    }

    var dashboardCapabilities: DashboardCapabilities {
        .init(proactivePractice: snapshot?.productionDashboard != nil)
    }

    /// The single value the Today, Practice and Progress views render.
    var dashboardState: DashboardViewState {
        DashboardViewStateAdapter.make(from: snapshot, bank: dashboardBankFacts,
                                       capabilities: dashboardCapabilities, loadFailure: loadFailure)
    }
}
