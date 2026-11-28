import XCTest
@testable import Earnly

@MainActor
final class DashboardViewStateTests: XCTestCase {
    private func snapshot(_ configure: (inout ServiceSnapshot) -> Void) -> ServiceSnapshot {
        var s = ServiceSnapshot.fresh(provenance: .simulated)
        s.authorization = .approved
        s.selection = ActivitySelectionSummary(id: UUID(), applications: 1, categories: 0, webDomains: 0)
        s.cycleID = UUID()
        configure(&s)
        return s
    }

    func testDurationFormatting() {
        XCTAssertEqual(DurationFormat.balance(seconds: 0), "0 min")
        XCTAssertEqual(DurationFormat.balance(seconds: 25 * 60), "25 min")
        XCTAssertEqual(DurationFormat.balance(seconds: 90 * 60), "1h 30m")
        XCTAssertEqual(DurationFormat.balance(seconds: 120 * 60), "2h")
        XCTAssertEqual(DurationFormat.balance(seconds: -5), "0 min")
        XCTAssertEqual(DurationFormat.spoken(seconds: 90 * 60), "1 hour 30 minutes")
        XCTAssertEqual(DurationFormat.spoken(seconds: 0), "0 minutes")
    }

    func testBankIsUnavailableNotZeroWhenNotConnected() {
        let s = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .available })
        XCTAssertNil(s.bankedSeconds)
        XCTAssertNil(s.studyStreakDays)
    }

    func testBankComesOnlyFromSuppliedFactsAndIsNonnegative() {
        let s = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .available },
                                               bank: .init(bankedSeconds: -30, studyStreakDays: 5))
        XCTAssertEqual(s.bankedSeconds, 0)
        XCTAssertEqual(s.studyStreakDays, 5)
    }

    func testConfiguredAllowanceIsNotRemainingTime() {
        let s = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .available })
        XCTAssertEqual(s.restrictionStatus, .unlockedMonitoring)
        XCTAssertEqual(s.activeAllowanceSeconds, 600)
        XCTAssertNil(s.remainingAllowanceSeconds)
        let measured = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .available; $0.remainingMinutes = 7 })
        XCTAssertEqual(measured.remainingAllowanceSeconds, 420)
    }

    func testPracticeIsGatedByCapabilityWhileUnlocked() {
        let s = snapshot { $0.stage = .available }
        let off = DashboardViewStateAdapter.make(from: s, capabilities: .init(proactivePractice: false))
        XCTAssertFalse(off.canStartPractice)
        XCTAssertNotNil(off.practiceUnavailableReason)
        let on = DashboardViewStateAdapter.make(from: s, capabilities: .init(proactivePractice: true))
        XCTAssertTrue(on.canStartPractice)
        XCTAssertEqual(on.practiceActionTitle, "Practice & earn 10 min")
    }

    func testRestrictedAndResume() {
        let restricted = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .restricted })
        XCTAssertEqual(restricted.restrictionStatus, .restricted)
        XCTAssertTrue(restricted.canStartPractice)
        let resumed = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .practiceInProgress })
        XCTAssertTrue(resumed.canResumePractice)
        XCTAssertEqual(resumed.practiceActionTitle, "Resume practice")
    }

    func testRewardDurationComesFromPolicy() {
        let s = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .restricted; $0.policy.rewardMinutes = 15 })
        XCTAssertEqual(s.rewardSeconds, 900)
        XCTAssertEqual(s.practiceActionTitle, "Practice & earn 15 min")
    }

    func testPendingRewardIsActivatingNotUnlocked() {
        let s = DashboardViewStateAdapter.make(from: snapshot {
            $0.stage = .rewardPending
            $0.pendingReward = PendingReward(sessionID: UUID(), minutes: 10, releaseFailed: false)
        })
        XCTAssertEqual(s.restrictionStatus, .activatingEarnedTime)
        XCTAssertEqual(s.pendingActivationSeconds, 600)
        XCTAssertFalse(s.canStartPractice)
    }

    func testAuthorizationAndFailureStatuses() {
        XCTAssertEqual(DashboardViewStateAdapter.make(from: ServiceSnapshot.fresh(provenance: .simulated)).restrictionStatus, .authorizationRequired)
        XCTAssertEqual(DashboardViewStateAdapter.make(from: snapshot { $0.stage = .failed(.monitoring) }).restrictionStatus, .monitoringUnavailable)
        var unselected = ServiceSnapshot.fresh(provenance: .simulated); unselected.authorization = .approved
        XCTAssertEqual(DashboardViewStateAdapter.make(from: unselected).restrictionStatus, .monitoringPaused)
        XCTAssertEqual(DashboardViewStateAdapter.make(from: nil).restrictionStatus, .checking)
    }

    func testHistoryAggregatesAndLifetimeIsIndependentOfBank() {
        let now = Date()
        let history = [
            RewardEntry(id: UUID(), earnedAt: now, minutes: 10, correct: 9, total: 10, thresholdReached: false),
            RewardEntry(id: UUID(), earnedAt: now.addingTimeInterval(-3 * 86_400), minutes: 10, correct: 7, total: 10, thresholdReached: false),
        ]
        let s = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .available; $0.earnedMinutes = 20; $0.rewardHistory = history },
                                               bank: .init(bankedSeconds: 0, studyStreakDays: nil), now: now)
        XCTAssertEqual(s.lifetimeEarnedSeconds, 1200)
        XCTAssertEqual(s.bankedSeconds, 0)
        XCTAssertEqual(s.earnedTodaySeconds, 600)
        XCTAssertEqual(s.totalQuestionsAnswered, 20)
        XCTAssertEqual(s.correctAnswers, 16)
        XCTAssertEqual(try XCTUnwrap(s.accuracy), 0.8, accuracy: 0.0001)
        XCTAssertEqual(s.completedSessions, 2)
        XCTAssertNil(s.studyStreakDays)
    }

    func testNoAnswersMeansNoAccuracy() {
        let s = DashboardViewStateAdapter.make(from: snapshot { $0.stage = .available })
        XCTAssertNil(s.accuracy)
    }

    func testDisconnectedServiceHasNoFabricatedHistory() {
        var d = ServiceSnapshot.fresh(provenance: .observed)
        d.authorization = .unavailable; d.stage = .authorizationUnavailable; d.earnedMinutes = nil
        let s = DashboardViewStateAdapter.make(from: d)
        XCTAssertNil(s.lifetimeEarnedSeconds)
        XCTAssertNil(s.totalQuestionsAnswered)
        XCTAssertNil(s.completedSessions)
    }
}
