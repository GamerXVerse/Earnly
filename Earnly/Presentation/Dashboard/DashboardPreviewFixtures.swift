#if DEBUG
import SwiftUI

/// Presentation-only fixtures for previews and UI-focused tests. These never feed production
/// views: `AppModel.dashboardState` is the only production source.
enum DashboardPreviewFixtures {
    private static func base(
        _ status: DashboardViewState.RestrictionStatus,
        banked: Int? = 0, allowance: Int? = nil, detail: String? = nil
    ) -> DashboardViewState {
        DashboardViewState(
            bankedSeconds: banked, activeAllowanceSeconds: allowance,
            lifetimeEarnedSeconds: 9_600, earnedTodaySeconds: 600, totalQuestionsAnswered: 160,
            correctAnswers: 134, accuracy: 134.0 / 160.0, completedSessions: 16, studyStreakDays: 5,
            recentRewards: [
                .init(id: UUID(), earnedAt: .now, rewardSeconds: 600, correct: 9, total: 10),
                .init(id: UUID(), earnedAt: .now.addingTimeInterval(-86_400), rewardSeconds: 600, correct: 8, total: 10),
            ],
            requiredQuestions: 10, rewardSeconds: 600, canStartPractice: false, canResumePractice: false,
            restrictionStatus: status, statusDetail: detail, isSimulated: false)
    }

    private static func empty(_ s: DashboardViewState) -> DashboardViewState {
        var s = s
        s.lifetimeEarnedSeconds = 0; s.earnedTodaySeconds = 0; s.totalQuestionsAnswered = 0
        s.correctAnswers = 0; s.accuracy = nil; s.completedSessions = 0; s.studyStreakDays = 0
        s.recentRewards = []
        return s
    }

    static var firstTime: DashboardViewState {
        var s = empty(base(.unlockedMonitoring, banked: 0, allowance: 600))
        s.canStartPractice = true
        return s
    }
    static var emptyBank: DashboardViewState {
        var s = base(.unlockedMonitoring, banked: 0, allowance: 600); s.canStartPractice = true; return s
    }
    static var positiveBank: DashboardViewState {
        var s = base(.unlockedMonitoring, banked: 5_400, allowance: 600); s.canStartPractice = true; return s
    }
    static var practiceInProgress: DashboardViewState {
        var s = base(.unlockedMonitoring, banked: 1_500, allowance: 600)
        s.canResumePractice = true; s.sessionProgress = .init(answered: 4, total: 10); return s
    }
    static var restrictedNoCredit: DashboardViewState {
        var s = base(.restricted, banked: 0, detail: "You've used your entertainment allowance. Complete a short practice session to earn more time.")
        s.statusTitle = "Time to earn it."; s.canStartPractice = true; return s
    }
    static var awaitingActivation: DashboardViewState {
        var s = base(.activatingEarnedTime, banked: 0, detail: "Your selected apps stay restricted until Earnly confirms access is back.")
        s.pendingActivationSeconds = 600; s.statusTitle = "Time earned. Restoring access."
        s.practiceUnavailableReason = "Your last session is still being recorded."; return s
    }
    static var monitoringDisabled: DashboardViewState {
        var s = base(.monitoringPaused, banked: 1_500, detail: "Choose individual apps or websites before starting monitoring.")
        s.statusTitle = "Choose the apps to manage"; s.statusTone = .warning
        s.remedialAction = (.chooseApps, "Choose apps"); return s
    }
    static var authorizationDenied: DashboardViewState {
        var s = base(.authorizationRequired, banked: 1_500, detail: "Access was declined, so Earnly isn't managing any apps. You can allow it in iOS Settings.")
        s.statusTitle = "Screen Time access is off"; s.statusTone = .warning
        s.remedialAction = (.reviewAccess, "Review access"); return s
    }
    static var serviceFailure: DashboardViewState {
        var s = base(.monitoringUnavailable, banked: nil, detail: "Earnly couldn't start monitoring your selected apps, so your allowance isn't being tracked.")
        s.statusTitle = "Monitoring isn't running"; s.statusTone = .warning
        s.remedialAction = (.retry, "Try again"); return s
    }
    /// Honest state while the bank service isn't connected: bank and streak are nil.
    static var bankNotConnected: DashboardViewState {
        var s = base(.unlockedMonitoring, banked: nil, allowance: 600); s.studyStreakDays = nil; return s
    }
    /// A measured remaining value, supplied only when the platform can verify it.
    static var measuredRemaining: DashboardViewState {
        var s = positiveBank; s.remainingAllowanceSeconds = 420; return s
    }

    static let all: [(String, DashboardViewState)] = [
        ("First time", firstTime), ("Empty bank", emptyBank), ("Positive bank", positiveBank),
        ("Practice in progress", practiceInProgress), ("Restricted, no credit", restrictedNoCredit),
        ("Awaiting activation", awaitingActivation), ("Monitoring disabled", monitoringDisabled),
        ("Authorization denied", authorizationDenied), ("Service failure", serviceFailure),
        ("Bank not connected", bankNotConnected), ("Measured remaining", measuredRemaining),
    ]
}

private struct TodayPreviewHost: View {
    let state: DashboardViewState
    var body: some View {
        ScrollView {
            TodayDashboardContent(state: state, actions: DashboardActions())
                .padding(.horizontal, EarnlySpacing.screenMargin)
        }
        .background(EarnlyColor.canvas)
    }
}

#Preview("First time") { TodayPreviewHost(state: DashboardPreviewFixtures.firstTime) }
#Preview("Empty bank") { TodayPreviewHost(state: DashboardPreviewFixtures.emptyBank) }
#Preview("Positive bank") { TodayPreviewHost(state: DashboardPreviewFixtures.positiveBank) }
#Preview("Positive bank, dark") { TodayPreviewHost(state: DashboardPreviewFixtures.positiveBank).preferredColorScheme(.dark) }
#Preview("Practice in progress") { TodayPreviewHost(state: DashboardPreviewFixtures.practiceInProgress) }
#Preview("Restricted, no credit") { TodayPreviewHost(state: DashboardPreviewFixtures.restrictedNoCredit) }
#Preview("Awaiting activation") { TodayPreviewHost(state: DashboardPreviewFixtures.awaitingActivation) }
#Preview("Monitoring disabled") { TodayPreviewHost(state: DashboardPreviewFixtures.monitoringDisabled) }
#Preview("Authorization denied") { TodayPreviewHost(state: DashboardPreviewFixtures.authorizationDenied) }
#Preview("Service failure") { TodayPreviewHost(state: DashboardPreviewFixtures.serviceFailure) }
#Preview("Bank not connected") { TodayPreviewHost(state: DashboardPreviewFixtures.bankNotConnected) }
#Preview("Large type") {
    TodayPreviewHost(state: DashboardPreviewFixtures.positiveBank).dynamicTypeSize(.accessibility2)
}
#endif
