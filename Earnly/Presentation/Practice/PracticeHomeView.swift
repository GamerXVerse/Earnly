import SwiftUI

/// Practice tab. Availability comes from `DashboardViewState.canStartPractice` /
/// `canResumePractice`; the view never assumes apps must be restricted first.
struct PracticeHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppRouter.self) private var router

    var body: some View {
        let state = model.dashboardState
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EarnlySpacing.xl) {
                    Text("Practice")
                        .font(EarnlyFont.pageTitle).foregroundStyle(EarnlyColor.ink)
                        .accessibilityAddTraits(.isHeader)

                    VStack(alignment: .leading, spacing: EarnlySpacing.xs) {
                        Text(headline(state)).earnlyOverline()
                        Text("\(state.requiredQuestions) questions")
                            .font(EarnlyFont.titleMedium).foregroundStyle(EarnlyColor.ink)
                        Text(body(state))
                            .font(EarnlyFont.body).foregroundStyle(EarnlyColor.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if state.canStartPractice || state.canResumePractice {
                        EarnlyButton(title: state.practiceActionTitle, trailingSymbol: "arrow.right") { router.startPractice() }
                            .accessibilityIdentifier("practice.start")
                    }

                    EarnlyDivider()

                    VStack(alignment: .leading, spacing: EarnlySpacing.sm) {
                        EarnlySectionHeader(title: "Preparing for") {
                            Button("Edit") { router.open(.exams) }
                                .font(EarnlyFont.secondaryEmphasis)
                                .foregroundStyle(EarnlyColor.brandText)
                                .frame(minHeight: EarnlyGeometry.minTouchTarget)
                        }
                        Text(model.profile.examSummary).font(EarnlyFont.body).foregroundStyle(EarnlyColor.ink)
                    }

                    if model.isSimulated {
                        EarnlyStatusMessage(kind: .development, title: "Simulated",
                                            text: "Development build with original sample questions. Real question sets arrive in a later phase.")
                    }
                }
                .padding(.horizontal, EarnlySpacing.screenMargin)
                .padding(.top, EarnlySpacing.md)
                .padding(.bottom, EarnlySpacing.xl)
            }
            .background(EarnlyColor.canvas)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func headline(_ state: DashboardViewState) -> String {
        if state.canResumePractice { return "Unfinished session" }
        return state.canStartPractice ? "Ready when you are" : "Not available"
    }

    private func body(_ state: DashboardViewState) -> String {
        let reward = DurationFormat.balance(seconds: state.rewardSeconds)
        if state.canResumePractice { return "Pick up where you left off. Finish the set to earn \(reward)." }
        if state.canStartPractice { return "Finish the set to earn \(reward) of screen time." }
        return state.practiceUnavailableReason ?? "Practice isn't available right now."
    }
}

#if DEBUG
#Preview("Practice home") {
    PracticeHomeView()
        .environment(AppModel(service: DevelopmentScreenTimeService(fixture: .thresholdReached), profile: .sample, hasCompletedOnboarding: true, defaults: nil))
        .environment(AppRouter())
}
#endif
