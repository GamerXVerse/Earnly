import Foundation
import Testing
@testable import EarnlySystems

struct NativeScreenTimeTests {
    @Test func proactiveRewardsPersistAndRedeemAcrossThreeGenerations() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        let initial = try fixture.registration()
        let empty = await coordinator.dashboard().dashboard
        #expect(empty.bankedSeconds == 0)
        #expect(empty.lifetimeEarnedSeconds == 0)
        #expect(empty.activeAllowanceSeconds == 600)
        #expect(empty.accuracy == nil)
        #expect(empty.canStartPractice)

        let first = try await fixture.complete(system)
        #expect(await system.dashboard().bankedSeconds == 600)
        let second = try await fixture.complete(system)
        #expect(first.id != second.id)
        let duplicate = try await coordinator.finishPractice(sessionID: first.id)
        #expect(duplicate.activatedAt == nil)
        #expect(try fixture.registration().cycleID == initial.cycleID)
        #expect(fixture.backend.shieldStatus() == .clear)

        let (_, reopened) = try fixture.open()
        try await reopened.activate()
        let restored = await reopened.dashboard().dashboard
        #expect(restored.bankedSeconds == 1_200)
        #expect(restored.earnedTodaySeconds == 1_200)
        #expect(restored.totalQuestionsAnswered == 20)
        #expect(restored.correctAnswers == 20)
        #expect(restored.completedSessions == 2)
        #expect(restored.studyStreakDays == 1)
        #expect(restored.accuracy == 1)
        #expect(restored.remainingAllowanceSeconds == nil)
        #expect(restored.screenTimeSavedSeconds == nil)
        #expect(restored.recentRewards.count == 2)

        let generations = 2
        var active = initial
        for remaining in (0..<generations).reversed() {
            #expect(try fixture.useSelectedApp(active, seconds: active.minutes * 60))
            #expect(try fixture.threshold(active))
            #expect(fixture.backend.shieldStatus() == .applied)
            #expect(await reopened.dashboard().dashboard.restrictionStatus == .activatingEarnedTime)
            try await reopened.activate()
            let next = try fixture.registration()
            #expect(next.cycleID != active.cycleID)
            #expect(try !fixture.threshold(active))
            #expect(try !fixture.useSelectedApp(next, seconds: 1))
            let snapshot = await reopened.dashboard().dashboard
            #expect(snapshot.bankedSeconds == remaining * 600)
            #expect(snapshot.lifetimeEarnedSeconds == 1_200)
            #expect(snapshot.restrictionStatus == .monitoring)
            #expect(snapshot.pendingActivationSeconds == 0)
            #expect(fixture.backend.shieldStatus() == .clear)
            active = next
        }

        #expect(try fixture.useSelectedApp(active, seconds: active.minutes * 60 - 1))
        try await reopened.activate()
        let exhausted = await reopened.dashboard().dashboard
        #expect(exhausted.restrictionStatus == .restricted)
        #expect(exhausted.bankedSeconds == 0)
        #expect(exhausted.lifetimeEarnedSeconds == 1_200)
        #expect(exhausted.lifetimeAllocatedSeconds == 1_200)
        #expect(exhausted.confirmedEarnedUsageSeconds == 1_200)
        #expect(fixture.backend.shieldStatus() == .applied)
    }

    @Test func redemptionUsesConfiguredChunkAcrossCreditsWithDifferentRewardTerms() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await coordinator.configure(policy: .init(requiredQuestions: 2, rewardedMinutes: 7),
                                        selection: fixture.selection)
        let first = try await fixture.complete(system)
        fixture.clock.advance(seconds: 60)
        try await fixture.configure(coordinator)
        let second = try await fixture.complete(system)
        #expect(await system.dashboard().bankedSeconds == 1_020)

        #expect(try fixture.threshold(fixture.registration()))
        try await coordinator.activate()
        #expect(try fixture.registration().minutes == 10)
        #expect(await system.dashboard().bankedSeconds == 420)
        #expect(await system.rewardLedger().transactions[first.id]?.allocatedSeconds == 420)
        #expect(await system.rewardLedger().transactions[second.id]?.allocatedSeconds == 180)

        #expect(try fixture.threshold(fixture.registration()))
        try await coordinator.activate()
        #expect(try fixture.registration().minutes == 7)
        #expect(await system.dashboard().bankedSeconds == 0)
        #expect(await system.dashboard().confirmedEarnedUsageSeconds == 600)

        #expect(try fixture.threshold(fixture.registration()))
        try await coordinator.activate()
        #expect(await system.dashboard().confirmedEarnedUsageSeconds == 1_020)
        #expect(await system.dashboard().lifetimeEarnedSeconds == 1_020)
    }

    @Test func failedRegistrationKeepsReservationDurableAndConcurrentEarningIsIndependent() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        _ = try await fixture.complete(system)
        let session = try await system.startPractice()
        for question in session.questions.dropLast() {
            _ = try await system.submitAnswer(sessionID: session.id, questionID: question.id,
                                              answerID: question.correctAnswerID)
        }
        let last = try #require(session.questions.last)
        #expect(await system.dashboard().bankedSeconds == 600)
        #expect(await system.dashboard().canResumePractice)
        #expect(try fixture.threshold(fixture.registration()))
        fixture.backend.fail(.install)

        async let completion = system.submitAnswer(sessionID: session.id, questionID: last.id,
                                                   answerID: last.correctAnswerID)
        await #expect(throws: ScreenTimeServiceError.monitoringFailed) { try await coordinator.activate() }
        let completed = try await completion
        #expect(completed.isComplete)
        let failed = await coordinator.dashboard().dashboard
        #expect(failed.lifetimeEarnedSeconds == 1_200)
        #expect(failed.bankedSeconds == 600)
        #expect(failed.pendingActivationSeconds == 600)
        #expect(failed.lifetimeAllocatedSeconds == 0)
        #expect(fixture.backend.shieldStatus() == .applied)

        let (_, reopened) = try fixture.open()
        try await reopened.retry()
        let recovered = await reopened.dashboard().dashboard
        #expect(recovered.bankedSeconds == 600)
        #expect(recovered.pendingActivationSeconds == 0)
        #expect(recovered.lifetimeAllocatedSeconds == 600)
        #expect(recovered.lifetimeEarnedSeconds == 1_200)
        #expect(fixture.backend.shieldStatus() == .clear)
    }

    @Test func expiredExposedAllowanceKeepsItsDebitAndAutomaticallyUsesOnlyUnallocatedCredit() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        _ = try await fixture.complete(system)
        _ = try await fixture.complete(system)
        #expect(try fixture.threshold(fixture.registration()))
        try await coordinator.activate()

        let expired = try fixture.registration()
        fixture.clock.advance(seconds: 24 * 60 * 60)
        try fixture.platform.expire(activity: expired.name)
        try await coordinator.activate()
        let snapshot = await coordinator.dashboard().dashboard
        #expect(snapshot.restrictionStatus == .monitoring)
        #expect(snapshot.lifetimeAllocatedSeconds == 1_200)
        #expect(snapshot.bankedSeconds == 0)
        #expect(snapshot.confirmedEarnedUsageSeconds == 0)
        #expect(snapshot.selection == fixture.selection.summary)
        #expect(snapshot.recentRewards.count == 2)

        try await coordinator.activate()
        #expect(try fixture.registration().cycleID != expired.cycleID)
        #expect(await system.dashboard().bankedSeconds == 0)
        #expect(await system.dashboard().lifetimeAllocatedSeconds == 1_200)
        #expect(await system.dashboard().confirmedEarnedUsageSeconds == 0)
        #expect(fixture.backend.shieldStatus() == .clear)
    }

    @Test func unusedReservationGetsFreshGenerationAfterScheduleExpires() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        _ = try await fixture.complete(system)
        #expect(try fixture.threshold(fixture.registration()))
        fixture.backend.fail(.install)
        await #expect(throws: ScreenTimeServiceError.monitoringFailed) { try await coordinator.activate() }
        let expired = try fixture.registration()
        #expect(!expired.releaseRequested)
        fixture.clock.advance(seconds: 24 * 60 * 60)
        let (_, reopened) = try fixture.open()
        try await reopened.activate()
        #expect(try fixture.registration().cycleID != expired.cycleID)
        let snapshot = await reopened.dashboard().dashboard
        #expect(snapshot.pendingActivationSeconds == 0)
        #expect(snapshot.lifetimeAllocatedSeconds == 600)
        #expect(snapshot.lifetimeEarnedSeconds == 600)
    }

    @Test func analyticsUsesLocalCompletionDaysAndIncludesIncompleteAnswerAttempts() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, _) = try fixture.open()
        let calendar = Calendar.current
        let next = try #require(calendar.date(byAdding: .day, value: 1, to: fixture.clock.date))
        let first = try await fixture.complete(system)
        fixture.clock.advance(seconds: next.timeIntervalSince(fixture.clock.date))
        var snapshot = await system.dashboard()
        #expect(snapshot.earnedTodaySeconds == 0)
        #expect(snapshot.bankedSeconds == 600)
        #expect(snapshot.studyStreakDays == 1)
        _ = try await fixture.complete(system)
        let incomplete = try await system.startPractice()
        let question = try #require(incomplete.questions.first)
        let wrong = try #require(question.options.first { $0.id != question.correctAnswerID })
        _ = try await system.submitAnswer(sessionID: incomplete.id, questionID: question.id, answerID: wrong.id)
        snapshot = await system.dashboard()
        #expect(snapshot.earnedTodaySeconds == 600)
        #expect(snapshot.bankedSeconds == 1_200)
        #expect(snapshot.studyStreakDays == 2)
        #expect(snapshot.completedSessions == 2)
        #expect(snapshot.totalQuestionsAnswered == 21)
        #expect(snapshot.correctAnswers == 20)
        #expect(snapshot.accuracy == 20.0 / 21)
        #expect(snapshot.recentRewards.last?.id == first.id)
        #expect(snapshot.canResumePractice)
        #expect(!snapshot.canStartPractice)
    }

    @Test func failedSelectionReplacementKeepsWorkingRegistrationAndBank() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        _ = try await fixture.complete(system)
        let original = try fixture.registration()
        let replacement = StoredActivitySelection(
            summary: .init(id: UUID(), applicationCount: 2, categoryCount: 0, webDomainCount: 0),
            opaqueSelection: Data([1, 2])
        )
        fixture.backend.fail(.install)
        await #expect(throws: ScreenTimeServiceError.monitoringFailed) {
            try await coordinator.configure(policy: .standard, selection: replacement)
        }
        #expect(try fixture.registration() == original)
        #expect(fixture.backend.registrationCount == 1)
        #expect(await coordinator.dashboard().dashboard.selection == fixture.selection.summary)
        #expect(await coordinator.dashboard().dashboard.restrictionStatus == .monitoring)
        #expect(await system.dashboard().bankedSeconds == 600)

        try await coordinator.configure(policy: .standard, selection: replacement)
        #expect(try fixture.registration().cycleID != original.cycleID)
        #expect(fixture.backend.registrationCount == 1)
        #expect(await coordinator.dashboard().dashboard.selection == replacement.summary)
        #expect(await system.dashboard().bankedSeconds == 600)
    }

    @Test func bankSurvivesDisablementAndExpandedExamChanges() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await coordinator.disable()
        _ = try await fixture.complete(system)
        #expect(await coordinator.dashboard().dashboard.restrictionStatus == .paused)
        #expect(await system.dashboard().bankedSeconds == 600)

        try await system.saveStudyProfile(.init(exams: [.psat]))
        try await fixture.configure(coordinator)
        let psat = try await fixture.complete(system)
        #expect(psat.questions.allSatisfy { $0.exam == .psat })
        try await coordinator.saveStudyProfile(.init(exams: [.act]))
        let act = try await fixture.complete(system)
        #expect(act.questions.allSatisfy { $0.exam == .act })
        #expect(fixture.backend.registrationCount > 0)
        try await coordinator.disable()

        let (_, reopened) = try fixture.open()
        let paused = await reopened.dashboard().dashboard
        #expect(paused.restrictionStatus == .paused)
        #expect(paused.bankedSeconds == 1_800)
        #expect(paused.lifetimeEarnedSeconds == 1_800)

        let oversizedPolicy = try ScreenTimePolicy(requiredQuestions: 10_000)
        let available = try ExamBank.loadBundled().questions(for: .init(exams: [.act]), count: Int.max).count
        await #expect(throws: PracticeError.insufficientQuestions(required: 10_000, available: available)) {
            try await reopened.configure(policy: oversizedPolicy, selection: fixture.selection)
        }
        #expect(fixture.backend.registrationCount == 0)
    }

    @Test func recoveryExcludesOnlyTheHostTokenOrTheAffectedAppSelection() throws {
        let selectionID = UUID()
        let apps: Set<Int> = [1, 2]
        let identified = HostShieldExclusion(selectionID: selectionID, opaqueToken: Data([1]))
        let unidentified = HostShieldExclusion(selectionID: selectionID, opaqueToken: nil)
        let decode: (Data) throws -> Int = { Int(try #require($0.first)) }

        #expect(try identified.applicationsToShield(apps, selectionID: selectionID, decode: decode) == [2])
        #expect(try unidentified.applicationsToShield(apps, selectionID: selectionID, decode: decode).isEmpty)
        #expect(try unidentified.applicationsToShield(apps, selectionID: UUID(), decode: decode) == apps)
    }

    @Test(arguments: [InitialAllowance.one, .five])
    func shortAllowancesRegisterAndRestrictAtTheSelectedThreshold(_ allowance: InitialAllowance) async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        let policy = try ScreenTimePolicy(initialAllowance: allowance)
        try await coordinator.configure(policy: policy, selection: fixture.selection)
        let registration = try fixture.registration()

        #expect(registration.minutes == allowance.rawValue)
        #expect(registration.end.timeIntervalSince(registration.start) >= 15 * 60)
        #expect(registration.releaseConfirmed)
        #expect(fixture.backend.shieldStatus() == .clear)

        try fixture.threshold(registration)
        #expect(fixture.backend.shieldStatus() == .applied)
        try await coordinator.activate()
        #expect(await system.dashboard().mostRecentThresholdMinutes == .available(allowance.rawValue, provenance: .observed))
        let completed = try await fixture.complete(system)
        let credit = try await coordinator.finishPractice(sessionID: completed.id)
        #expect(credit.earnedMinutes == 10)
        #expect(try fixture.registration().minutes == 10)
        #expect(fixture.backend.shieldStatus() == .clear)
    }

    @Test func initialAllowancePreferenceCanBeSavedBeforeAuthorizationAndSelection() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await coordinator.setUnconfiguredAllowance(.fifteen)
        let dashboard = await system.dashboard()
        #expect(dashboard.authorization == .notDetermined)
        #expect(dashboard.policy.initialAllowance == .fifteen)
        #expect(dashboard.policy.requiredQuestions == 10)
        #expect(fixture.backend.registrationCount == 0)

        let (reopened, restarted) = try fixture.open()
        let saved = await reopened.dashboard().policy
        try await restarted.configure(policy: saved, selection: fixture.selection)
        #expect(try fixture.registration().minutes == 15)
        await #expect(throws: LifecycleError.configurationLocked) {
            try await restarted.setUnconfiguredAllowance(.ten)
        }
    }

    #if DEBUG
    @Test func developmentResetClearsStoredLearningAndScreenTimeData() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await system.saveStudyProfile(.init(exams: [.sat]))
        try await coordinator.configure(policy: .init(initialAllowance: .one), selection: fixture.selection)
        try fixture.threshold(fixture.registration())
        try await coordinator.activate()
        let completed = try await fixture.complete(system)
        _ = try await coordinator.finishPractice(sessionID: completed.id)
        let stale = try fixture.registration()
        try fixture.threshold(stale)
        try await coordinator.activate()
        let unfinished = try await system.startPractice()
        let question = try #require(unfinished.questions.first)
        _ = try await system.submitAnswer(sessionID: unfinished.id, questionID: question.id,
                                          answerID: question.correctAnswerID)
        try fixture.platform.journal.update {
            $0.hostShieldExclusion = HostShieldExclusion(selectionID: fixture.selection.summary.id, opaqueToken: nil)
        }
        #expect(fixture.backend.shieldStatus() == .applied)

        try await coordinator.resetDevelopmentData()

        #expect(fixture.backend.registrationCount == 0)
        #expect(fixture.backend.shieldStatus() == .clear)
        #expect(try fixture.platform.journal.read() == ScreenTimeRecord())
        #expect(try fixture.threshold(stale) == false)
        let (reopened, _) = try fixture.open()
        #expect(await reopened.dashboard().policy == .standard)
        #expect(await reopened.dashboard().restriction == .unconfigured)
        #expect(await reopened.dashboard().selection == nil)
        #expect(await reopened.studyProfile() == StudyProfile())
        #expect(await reopened.rewardLedger().transactions.isEmpty)
        await #expect(throws: PracticeError.unknownSession) { try await reopened.session(id: unfinished.id) }
        await #expect(throws: PracticeError.unknownSession) { try await reopened.session(id: completed.id) }
        #expect(await system.rewardLedger().transactions.isEmpty)
    }

    @Test func developmentResetCanRetryWhenStoppingMonitoringFails() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await system.saveStudyProfile(.init(exams: [.sat]))
        try await fixture.configure(coordinator)
        fixture.backend.fail(.stop)

        await #expect(throws: ScreenTimeServiceError.monitoringFailed) {
            try await coordinator.resetDevelopmentData()
        }
        #expect(await system.studyProfile().exams == [.sat])
        #expect(try fixture.platform.journal.read().retiring)
        try await coordinator.resetDevelopmentData()
        #expect(await system.studyProfile() == StudyProfile())
        #expect(try fixture.platform.journal.read() == ScreenTimeRecord())
    }
    #endif

    @Test func coldLaunchRefreshKeepsBackgroundShieldUntilPracticeIsCompleted() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (_, original) = try fixture.open()
        try await fixture.configure(original)
        let first = try fixture.registration()
        try fixture.threshold(first)

        // Model a fresh AuthorizationCenter before the OS refresh completes.
        await fixture.authorization.setAuthorization(.notDetermined)
        await fixture.authorization.failNext(.authorization)
        let (reopened, restarted) = try fixture.open()
        try await restarted.activate()
        #expect(await reopened.dashboard().authorization == .unavailable)
        #expect(try fixture.registration().threshold != nil)
        #expect(fixture.backend.shieldStatus() == .applied)

        // A new launch with successful authorization reuses the original receipt.
        let (recovered, relaunched) = try fixture.open()
        try await relaunched.activate()
        try await relaunched.activate()
        #expect(try fixture.registration().cycleID == first.cycleID)
        #expect(await relaunched.dashboard().monitoring == .shielded)
        #expect(await recovered.dashboard().restriction == .restricted)
        #expect(await recovered.rewardLedger().transactions.isEmpty)

        let completed = try await fixture.complete(recovered)
        _ = try await relaunched.finishPractice(sessionID: completed.id)
        #expect(try fixture.registration().cycleID != first.cycleID)
        #expect(fixture.backend.shieldStatus() == .clear)
        #expect(await recovered.rewardLedger().transactions.count == 1)
    }

    @Test func changingSettingsCannotDiscardAnUnreconciledThreshold() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (_, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        let first = try fixture.registration()
        try fixture.threshold(first)

        await #expect(throws: LifecycleError.configurationLocked) {
            try await coordinator.configure(policy: .standard, selection: fixture.selection)
        }
        #expect(try fixture.registration().cycleID == first.cycleID)
        #expect(fixture.backend.shieldStatus() == .applied)
        try await coordinator.activate()
        #expect(await coordinator.dashboard().monitoring == .shielded)
    }

    @Test(arguments: [InitialAllowance.one, .five, .ten, .fifteen])
    func warnsOnceForTheCurrentReleasedGeneration(_ allowance: InitialAllowance) async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (_, coordinator) = try fixture.open()
        try await coordinator.configure(policy: .init(initialAllowance: allowance), selection: fixture.selection)
        let first = try fixture.registration()
        let leads: [InitialAllowance: Int] = [.one: 5, .five: 60, .ten: 120, .fifteen: 180]
        #expect(try fixture.platform.claimWarning(activity: first.name, event: "unrelated") == nil)
        #expect(try fixture.platform.claimWarning(activity: "stale", event: first.eventName) == nil)
        #expect(try fixture.platform.claimWarning(activity: first.name, event: first.eventName) == leads[allowance])
        #expect(try fixture.platform.claimWarning(activity: first.name, event: first.eventName) == nil)
        try fixture.threshold(first)
        #expect(try fixture.platform.claimWarning(activity: first.name, event: first.eventName) == nil)
        #expect(fixture.backend.shieldStatus() == .applied)
    }

    @Test(arguments: [1, 10])
    func reopensAndRepeatsEarnedAllowanceWithFreshUsage(_ minutesAndQuestions: Int) async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        let policy = try ScreenTimePolicy(initialAllowance: .one, requiredQuestions: minutesAndQuestions,
                                          rewardedMinutes: minutesAndQuestions)
        try await coordinator.configure(policy: policy, selection: fixture.selection)
        let first = try fixture.registration()
        let firstCycle = try #require(await system.currentCycle())

        // Deliver usage only while the selected app is reported as foreground.
        #expect(try fixture.useSelectedApp(first, seconds: 30) == false)
        fixture.clock.advance(seconds: 600)
        #expect(fixture.backend.shieldStatus() == .clear)
        #expect(try fixture.useSelectedApp(first, seconds: 30))
        try await coordinator.activate()
        var current = first

        for rewardCount in 1...2 {
            let session = try await fixture.complete(system)
            #expect(session.attempts.count == minutesAndQuestions)
            let credit = try await coordinator.finishPractice(sessionID: session.id)
            #expect(credit.earnedMinutes == minutesAndQuestions)
            #expect(credit.activatedAt != nil)

            let next = try fixture.registration()
            #expect(next.cycleID != current.cycleID)
            #expect(next.minutes == minutesAndQuestions)
            #expect(fixture.backend.registrationCount == 1)
            #expect(try fixture.threshold(current) == false)
            let (reopened, relaunched) = try fixture.open()
            try await relaunched.activate()
            let activeCycle = try #require(await reopened.currentCycle())
            #expect(activeCycle.id != firstCycle.id)
            #expect(await relaunched.dashboard().monitoring == .registered(activeCycle))

            let seconds = minutesAndQuestions * 60
            #expect(try fixture.useSelectedApp(next, seconds: seconds / 2) == false)
            fixture.clock.advance(seconds: 900)
            #expect(fixture.backend.shieldStatus() == .clear)
            #expect(try fixture.useSelectedApp(next, seconds: seconds / 2))
            // The extension re-applies the shield before the host reconciles the receipt.
            #expect(fixture.backend.shieldStatus() == .applied)
            try await coordinator.activate()
            #expect(await coordinator.dashboard().monitoring == .shielded)
            #expect(await system.rewardLedger().transactions.count == rewardCount)
            #expect(try await coordinator.finishPractice(sessionID: session.id).consumedAtLeastMinutes == minutesAndQuestions)
            current = next
        }
    }

    @Test func losingRegistrationDuringShieldReleaseKeepsCreditUnactivated() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        try fixture.threshold(fixture.registration())
        try await coordinator.activate()
        let session = try await fixture.complete(system)

        fixture.backend.fail(.loseRegistrationOnClear)
        await #expect(throws: ScreenTimeServiceError.monitoringInterrupted) {
            try await coordinator.finishPractice(sessionID: session.id)
        }
        #expect(fixture.backend.shieldStatus() == .applied)
        #expect(await coordinator.dashboard().monitoring == .interrupted)
        #expect(await system.rewardLedger().transactions[session.id]?.activatedAt == nil)

        let (reopened, relaunched) = try fixture.open()
        try await relaunched.activate()
        #expect(fixture.backend.registrationCount == 0)
        #expect(fixture.backend.shieldStatus() == .applied)
        #expect(await reopened.rewardLedger().transactions.count == 1)
        #expect(await reopened.rewardLedger().transactions[session.id]?.activatedAt == nil)
        #expect(await reopened.dashboard().lifetimeAllocatedSeconds == 600)
        #expect(await reopened.dashboard().confirmedEarnedUsageSeconds == 0)
        #expect(await reopened.dashboard().restriction == .restricted)
    }

    @Test func registerAndReleaseFailuresKeepTheSameRewardAcrossRelaunch() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        try fixture.threshold(fixture.registration())
        try await coordinator.activate()
        let session = try await fixture.complete(system)
        fixture.backend.fail(.install)
        await #expect(throws: ScreenTimeServiceError.monitoringFailed) {
            try await coordinator.finishPractice(sessionID: session.id)
        }
        let generation = try fixture.registration().cycleID
        #expect(await system.rewardLedger().transactions[session.id]?.activatedAt == nil)
        #expect(fixture.backend.shieldStatus() == .applied)

        let (restored, restarted) = try fixture.open()
        fixture.backend.fail(.clear)
        await #expect(throws: ScreenTimeServiceError.shieldingFailed) { try await restarted.activate() }
        let nativeDashboard = await restarted.dashboard()
        #expect(nativeDashboard.rewardReleasePending)
        #expect(nativeDashboard.dashboard.restriction == .failed(.shield))
        let installCount = fixture.backend.installCount
        #expect(try fixture.registration().cycleID == generation)
        #expect(await restored.rewardLedger().transactions[session.id]?.activatedAt == nil)

        let (recovered, resumed) = try fixture.open()
        try await resumed.activate()
        try await resumed.retry()
        #expect(fixture.backend.installCount == installCount)
        #expect(await recovered.rewardLedger().transactions.count == 1)
        #expect(await recovered.rewardLedger().transactions[session.id]?.activatedAt != nil)
    }

    @Test func callbackBetweenReleaseEffectAndHostCommitIsRecoveredWithoutClearingShield() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        try fixture.threshold(fixture.registration())
        try await coordinator.activate()
        let session = try await fixture.complete(system)
        _ = try await system.grantReward(for: session.id)
        let cycle = try #require(await system.currentCycle())
        try fixture.platform.install(cycle: cycle, selection: fixture.selection.summary)
        try await system.handle(.monitoringInstalled(cycleID: cycle.id))
        try fixture.platform.release(cycleID: cycle.id)
        try fixture.threshold(fixture.registration())

        let (restored, restarted) = try fixture.open()
        try await restarted.activate()
        let credit = try #require(await restored.rewardLedger().transactions[session.id])
        #expect(credit.consumedAtLeastMinutes == 10)
        #expect(fixture.backend.shieldStatus() == .applied)
        #expect(await restarted.dashboard().monitoring == .shielded)
    }

    @Test func callbackBeforeConfirmedReleaseDoesNotMarkRewardActivated() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        try fixture.threshold(fixture.registration())
        try await coordinator.activate()
        let session = try await fixture.complete(system)
        fixture.backend.fail(.clear)
        await #expect(throws: ScreenTimeServiceError.shieldingFailed) {
            try await coordinator.finishPractice(sessionID: session.id)
        }
        let registration = try fixture.registration()
        #expect(registration.releaseRequested && !registration.releaseConfirmed)
        try fixture.threshold(registration)

        let (restored, restarted) = try fixture.open()
        try await restarted.activate()
        #expect(await restored.dashboard().restriction == .restricted)
        #expect(await restored.rewardLedger().transactions[session.id]?.activatedAt == nil)
        #expect(await restored.dashboard().lifetimeAllocatedSeconds == 600)
        #expect(await restored.dashboard().confirmedEarnedUsageSeconds == 0)
        #expect(fixture.backend.shieldStatus() == .applied)
    }

    @Test func finalAnswerCommitsCreditBeforeForegroundRecovery() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        try fixture.threshold(fixture.registration())
        try await coordinator.activate()
        let session = try await fixture.complete(system)
        #expect(await system.rewardLedger().transactions[session.id]?.earnedSeconds == 600)

        let (restored, restarted) = try fixture.open()
        try await restarted.activate()
        #expect(await restored.rewardLedger().transactions[session.id]?.activatedAt != nil)
        #expect(await restored.rewardLedger().transactions.count == 1)
    }

    @Test func earlyCallbackFencesReleaseAndRequiresFreshGeneration() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.platform.prepareSelectionForTest(fixture, system: system)
        let cycle = try #require(await system.currentCycle())
        try fixture.platform.install(cycle: cycle, selection: fixture.selection.summary)
        try fixture.threshold(fixture.registration())
        try await coordinator.activate()
        #expect(await system.dashboard().restriction == .failed(.thresholdBeforeRelease))
        #expect(fixture.backend.shieldStatus() == .applied)
        try await coordinator.retry()
        #expect(try fixture.registration().cycleID != cycle.id)
        #expect(fixture.backend.shieldStatus() == .clear)
    }

    @Test func intervalEndAndMissingRegistrationDoNotRearmOrEarnCredit() async throws {
        for lostRegistration in [false, true] {
            let fixture = NativeFixture()
            defer { fixture.remove() }
            let (system, coordinator) = try fixture.open()
            try await fixture.configure(coordinator)
            let first = try fixture.registration()
            if lostRegistration {
                try fixture.backend.stop(name: first.name)
            } else {
                fixture.clock.advance(seconds: 24 * 60 * 60)
                try fixture.platform.expire(activity: first.name)
            }
            try await coordinator.activate()
            #expect(await system.dashboard().restriction == .restricted)
            #expect(fixture.backend.shieldStatus() == .applied)
            #expect(await system.rewardLedger().transactions.isEmpty)
            let (reopened, relaunched) = try fixture.open()
            try await relaunched.activate()
            #expect(await reopened.dashboard().policy.isEnabled)
            #expect(await reopened.dashboard().selection == fixture.selection.summary)
            #expect(await reopened.dashboard().restriction == .restricted)
            #expect(try fixture.registration().cycleID == first.cycleID)
            #expect(fixture.backend.installCount == 1)
            #expect(try !fixture.threshold(first))

            let completed = try await fixture.complete(reopened)
            _ = try await relaunched.finishPractice(sessionID: completed.id)
            #expect(try fixture.registration().cycleID != first.cycleID)
            #expect(fixture.backend.shieldStatus() == .clear)
            try await relaunched.disable()
            let (_, disabled) = try fixture.open()
            try await disabled.activate()
            #expect(await disabled.dashboard().dashboard.restrictionStatus == .paused)
            #expect(fixture.backend.registrationCount == 0)
            #expect(fixture.backend.shieldStatus() == .clear)
        }
    }

    @Test func disableFencesCallbacksEvenWithPartialFailureAndRetainsEarnedReward() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        let initial = try fixture.registration()
        try fixture.threshold(initial)
        try await coordinator.activate()
        let session = try await fixture.complete(system)
        let credit = try await system.grantReward(for: session.id)

        fixture.backend.fail(.stop)
        await #expect(throws: ScreenTimeServiceError.monitoringFailed) { try await coordinator.disable() }
        #expect(await coordinator.dashboard().monitoring == .cleanupPending)
        #expect(fixture.backend.shieldStatus() == .clear)
        try fixture.threshold(initial)
        #expect(fixture.backend.shieldStatus() == .clear)
        fixture.backend.fail(.clear)
        await #expect(throws: ScreenTimeServiceError.shieldingFailed) { try await coordinator.disable() }

        await fixture.authorization.setAuthorization(.notDetermined)
        let (restored, restarted) = try fixture.open()
        try await restarted.activate()
        #expect(await restored.dashboard().policy.isEnabled == false)
        #expect(try await restored.grantReward(for: session.id) == credit)
        await fixture.authorization.setAuthorization(.approved)
        try await fixture.configure(restarted)
        #expect(try await restored.grantReward(for: session.id).activatedAt != nil)
        #expect(await restored.rewardLedger().transactions.count == 1)
    }

    @Test func revocationWipesOpaqueSelectionAndRequiresRepick() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        try fixture.threshold(fixture.registration())
        try await coordinator.activate()
        let session = try await system.startPractice()
        await fixture.authorization.setAuthorization(.denied)
        try await coordinator.activate()
        #expect(await system.dashboard().authorization == .revoked)
        #expect(try fixture.platform.journal.read().selection == nil)
        #expect(fixture.backend.registrationCount == 0)
        #expect(fixture.backend.shieldStatus() == .clear)

        await fixture.authorization.setAuthorization(.approved)
        try await coordinator.activate()
        #expect(await system.dashboard().restriction == .selectionRequired)
        try await fixture.configure(coordinator)
        #expect(try await system.startPractice().id == session.id)
    }

    @Test func corruptAndIncompatibleJournalBytesSurviveCleanup() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        let first = try fixture.registration()
        try fixture.threshold(first)
        let file = fixture.platform.journal.directory.appendingPathComponent("screen-time.json")
        let bytes = Data(#"{"version":97}"#.utf8)
        try bytes.write(to: file, options: .atomic)
        #expect(throws: ScreenTimePersistenceError.unsupportedVersion(97)) { try fixture.threshold(first) }
        await #expect(throws: ScreenTimePersistenceError.unsupportedVersion(97)) { try await coordinator.disable() }
        #expect(fixture.backend.shieldStatus() == .clear)
        #expect(fixture.backend.registrationCount == 0)
        #expect(try Data(contentsOf: file) == bytes)
        #expect(await system.dashboard().policy.isEnabled == false)
        try Data("broken".utf8).write(to: file, options: .atomic)
        #expect(throws: ScreenTimePersistenceError.corrupt) { try fixture.platform.journal.read() }
    }

    @Test func checkpointRestoresMissingRegistrationShieldWithoutTheHost() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (_, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        let original = try fixture.registration()
        try fixture.backend.stop(name: original.name)
        try fixture.platform.checkpoint(activity: GenerationScreenTime.checkpointActivity)
        #expect(try fixture.registration().expired)
        #expect(fixture.backend.shieldStatus() == .applied)
        #expect(try !fixture.threshold(original))

        let (reopened, relaunched) = try fixture.open()
        try await relaunched.activate()
        #expect(await reopened.dashboard().restriction == .restricted)
        #expect(await reopened.dashboard().selection == fixture.selection.summary)
    }

    @Test func elapsedWindowSpansDSTAndMidnightWithoutReinstallingHealthyRegistration() async throws {
        let instant = try #require(ISO8601DateFormatter().date(from: "2026-11-01T03:30:00Z"))
        let fixture = NativeFixture(clock: NativeTestClock(date: instant))
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        let original = try fixture.registration()
        #expect(original.timeZoneID == TimeZone.gmt.identifier)
        #expect(original.end.timeIntervalSince(original.start) == 86_400)

        let zone = try #require(TimeZone(identifier: "America/New_York"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        fixture.clock.advance(seconds: 5 * 60 * 60)
        let later = fixture.clock.date
        #expect(!calendar.isDate(instant, inSameDayAs: later))
        #expect(zone.secondsFromGMT(for: instant) != zone.secondsFromGMT(for: later))
        #expect(later < original.end)
        try fixture.platform.checkpoint(activity: GenerationScreenTime.checkpointActivity)
        try await coordinator.activate()
        try await coordinator.activate()
        #expect(await system.dashboard().policy.isEnabled)
        #expect(try fixture.registration() == original)
        #expect(fixture.backend.installCount == 1)
        #expect(fixture.backend.shieldStatus() == .clear)
    }

    @Test func missingUnreleasedRegistrationIsRestoredWhenApproved() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.platform.prepareSelectionForTest(fixture, system: system)
        let cycle = try #require(await system.currentCycle())
        try fixture.platform.install(cycle: cycle, selection: fixture.selection.summary)
        let missing = try fixture.registration()
        try await system.handle(.monitoringInstalled(cycleID: cycle.id))
        try fixture.backend.stop(name: missing.name)

        try await coordinator.activate()
        let recovered = try fixture.registration()
        #expect(recovered.cycleID != cycle.id)
        #expect(recovered.releaseConfirmed)
        #expect(try !fixture.threshold(missing))
        #expect(await coordinator.dashboard().monitoring == .registered(try #require(await system.currentCycle())))
        try await coordinator.activate()
        #expect(fixture.backend.installCount == 2)
    }

    @Test func failedRevocationCleanupKeepsIntentWhenAuthorizationReturns() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        await fixture.authorization.setAuthorization(.denied)
        fixture.backend.fail(.stop)
        await #expect(throws: ScreenTimeServiceError.monitoringFailed) { try await coordinator.activate() }
        #expect(await system.dashboard().authorization == .revoked)
        #expect(await system.dashboard().policy.isEnabled)

        await fixture.authorization.setAuthorization(.approved)
        let (restored, restarted) = try fixture.open()
        try await restarted.activate()
        #expect(await restored.dashboard().policy.isEnabled)
        #expect(await restored.dashboard().restriction == .selectionRequired)
        #expect(fixture.backend.registrationCount == 0)
        #expect(fixture.backend.shieldStatus() == .clear)
    }

    @Test func simultaneousHostRecoveryAndExtensionExpiryKeepOneGeneration() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        let original = try fixture.registration()
        _ = try await fixture.complete(system)
        fixture.clock.advance(seconds: 86_400)

        async let callback: Bool = fixture.platform.expire(activity: original.name)
        try await coordinator.activate()
        _ = try await callback

        let replacement = try fixture.registration()
        #expect(replacement.cycleID != original.cycleID)
        #expect(replacement.releaseConfirmed)
        #expect(try !fixture.platform.expire(activity: original.name))
        #expect(try !fixture.threshold(original))
        #expect(await system.dashboard().lifetimeAllocatedSeconds == 600)
        #expect(await system.dashboard().confirmedEarnedUsageSeconds == 0)
        #expect(fixture.backend.installCount == 2)
        #expect(fixture.backend.shieldStatus() == .clear)
    }

    @Test func repickingAfterRevocationOfOpenAllowanceDoesNotGrantAnotherInitialAllowance() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (system, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        await fixture.authorization.setAuthorization(.revoked)
        try await coordinator.activate()
        #expect(await system.dashboard().authorization == .revoked)

        await fixture.authorization.setAuthorization(.approved)
        try await coordinator.activate()
        try await fixture.configure(coordinator)
        #expect(fixture.backend.installCount == 1)
        #expect(fixture.backend.shieldStatus() == .applied)
        #expect(await system.dashboard().restriction == .restricted)
        #expect(await system.dashboard().policy.isEnabled)
    }

    @Test func concurrentJournalWritersObserveTheLatestCommittedState() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (_, coordinator) = try fixture.open()
        try await fixture.configure(coordinator)
        let original = try fixture.registration()
        let path = fixture.platform.journal.directory
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    try ScreenTimeJournal(directory: path).update { record in
                        var active = try #require(record.registration)
                        active.releaseConfirmed.toggle()
                        record.registration = active
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(try fixture.registration() == original)
    }

    @Test func emptySelectionCannotBeCommittedOrRegistered() async throws {
        let fixture = NativeFixture()
        defer { fixture.remove() }
        let (_, coordinator) = try fixture.open()
        let empty = StoredActivitySelection(
            summary: ActivitySelection(id: UUID(), applicationCount: 0, categoryCount: 0, webDomainCount: 0),
            opaqueSelection: Data([1])
        )
        await #expect(throws: ScreenTimePersistenceError.corrupt) {
            try await coordinator.configure(policy: .standard, selection: empty)
        }
        #expect(fixture.backend.registrationCount == 0)
        #expect(try fixture.platform.journal.read().selection == nil)
    }
}

private struct NativeFixture {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let backend = FakeScreenTimeBackend()
    var clock = NativeTestClock()
    let authorization = SimulatedScreenTime(authorization: .approved)
    let selection = StoredActivitySelection(
        summary: ActivitySelection(id: UUID(), applicationCount: 1, categoryCount: 0, webDomainCount: 0),
        opaqueSelection: Data([1])
    )

    var platform: GenerationScreenTime {
        GenerationScreenTime(journal: ScreenTimeJournal(directory: directory.appendingPathComponent("shared")),
                             backend: backend, now: { [clock] in clock.date })
    }

    func open() throws -> (EarnlySystem, ScreenTimeCoordinator) {
        let system = try EarnlySystem(fileURL: directory.appendingPathComponent("private/state.json"),
                                     provenance: .observed, now: { [clock] in clock.date })
        let coordinator = ScreenTimeCoordinator(system: system, authorization: authorization, platform: platform)
        return (system, coordinator)
    }

    func configure(_ coordinator: ScreenTimeCoordinator) async throws {
        try await coordinator.configure(policy: .standard, selection: selection)
    }

    func registration() throws -> MonitoringRegistration {
        try #require(platform.journal.read().registration)
    }

    @discardableResult
    func threshold(_ registration: MonitoringRegistration) throws -> Bool {
        try platform.threshold(activity: registration.name, event: registration.eventName, reachedAt: clock.date)
    }

    func useSelectedApp(_ registration: MonitoringRegistration, seconds: Int) throws -> Bool {
        clock.advance(seconds: TimeInterval(seconds))
        guard backend.crossedThreshold(registration, using: seconds) else { return false }
        return try threshold(registration)
    }

    func complete(_ system: EarnlySystem) async throws -> PracticeSession {
        var session = try await system.startPractice()
        for question in session.questions {
            session = try await system.submitAnswer(sessionID: session.id, questionID: question.id,
                                                   answerID: question.correctAnswerID)
        }
        return session
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

private extension GenerationScreenTime {
    func prepareSelectionForTest(_ fixture: NativeFixture, system: EarnlySystem) async throws {
        try await system.handle(.authorizationChanged(.approved))
        try prepareSelection(fixture.selection)
        try await system.configure(policy: .standard, selection: fixture.selection.summary)
    }
}

// All mutable test-double state is accessed under the lock.
private final class NativeTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date

    init(date: Date = Date(timeIntervalSince1970: 1_760_000_000)) { value = date }
    var date: Date { lock.withLock { value } }
    func advance(seconds: TimeInterval) { lock.withLock { value.addTimeInterval(seconds) } }
}

private final class FakeScreenTimeBackend: ScreenTimeBackend, @unchecked Sendable {
    enum Failure: Hashable { case install, stop, clear, loseRegistrationOnClear }
    private let lock = NSLock()
    private var registrations: [String: MonitoringRegistration] = [:]
    private var failed: Set<Failure> = []
    private var installs = 0
    private var usageSeconds: [UUID: Int] = [:]
    private var shield: ShieldStatus = .clear

    var registrationCount: Int { lock.withLock { registrations.count } }
    var installCount: Int { lock.withLock { installs } }

    func fail(_ failure: Failure) { lock.withLock { _ = failed.insert(failure) } }

    func install(_ registration: MonitoringRegistration, selection: StoredActivitySelection) throws {
        try lock.withLock {
            if failed.remove(.install) != nil { throw ScreenTimeServiceError.monitoringFailed }
            registrations[registration.name] = registration
            usageSeconds[registration.cycleID] = 0
            installs += 1
        }
    }

    func contains(_ registration: MonitoringRegistration, selection: StoredActivitySelection) -> Bool {
        lock.withLock { registrations[registration.name]?.cycleID == registration.cycleID }
    }

    func crossedThreshold(_ registration: MonitoringRegistration, using seconds: Int) -> Bool {
        lock.withLock {
            guard registrations[registration.name] != nil else { return false }
            let previous = usageSeconds[registration.cycleID, default: 0]
            let updated = previous + seconds
            usageSeconds[registration.cycleID] = updated
            let threshold = registration.minutes * 60
            return previous < threshold && updated >= threshold
        }
    }

    func stop(name: String) throws {
        try lock.withLock {
            if failed.remove(.stop) != nil { throw ScreenTimeServiceError.monitoringFailed }
            registrations[name] = nil
        }
    }

    func stopOthers(keeping name: String?) throws {
        try lock.withLock {
            if failed.remove(.stop) != nil { throw ScreenTimeServiceError.monitoringFailed }
            registrations = registrations.filter { $0.key == name }
        }
    }

    func ensureCheckpoint() {}
    func stopCheckpoint() {}

    func apply(_ selection: StoredActivitySelection, excludingHost: HostShieldExclusion?) { lock.withLock { shield = .applied } }

    func clear() throws {
        try lock.withLock {
            if failed.remove(.clear) != nil { throw ScreenTimeServiceError.shieldingFailed }
            shield = .clear
            if failed.remove(.loseRegistrationOnClear) != nil { registrations.removeAll() }
        }
    }

    func shieldStatus() -> ShieldStatus { lock.withLock { shield } }
}
