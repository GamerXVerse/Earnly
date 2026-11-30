import SwiftUI

/// Practice tab. Availability comes from `DashboardViewState.canStartPractice` /
/// `canResumePractice`; the view never assumes apps must be restricted first.
struct PracticeHomeView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppRouter.self) private var router
    @State private var isConfirmingSATConsent = false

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
                        if model.profile.selectedExams == [.ap] && !model.profile.hasConcreteExam {
                            Text("Choose a supported exam or use the offline SAT bank.")
                                .font(EarnlyFont.caption).foregroundStyle(EarnlyColor.inkSecondary)
                        } else if model.profile.supportedExamCount > 1 {
                            Text("Each session uses one exam. Earnly rotates through your selected exams.")
                                .font(EarnlyFont.caption).foregroundStyle(EarnlyColor.inkSecondary)
                        }
                    }

                    if model.satConsentEnabled || (model.satAIAvailable
                        && (model.profile.selectedExams.isEmpty || model.profile.selectedExams.contains(.sat))) {
                        EarnlyDivider()
                        personalization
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
            .task(id: model.satConsentEnabled) { model.prefetchSATPractice() }
        }
    }

    private var personalization: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.sm) {
            Toggle("AI-personalized SAT practice", isOn: Binding(
                get: { model.satConsentEnabled },
                set: { enabled in
                    if enabled { isConfirmingSATConsent = true }
                    else { Task { await model.setSATConsent(false) } }
                }
            ))
            .disabled(model.isChangingSATConsent)
            .confirmationDialog("Allow AI-personalized practice?", isPresented: $isConfirmingSATConsent, titleVisibility: .visible) {
                Button("I’m 18 or older and agree") { Task { await model.setSATConsent(true) } }
                Button("Keep practice offline", role: .cancel) {}
            } message: {
                Text("Earnly shares selected SAT math question types with Groq to prepare future sessions. Your answers and practice history stay on this device. Turn AI practice off here to remove generated questions that haven’t been assigned.")
            }
            Text("Groq-hosted AI practice is optional and available to adults. You can always practice from the offline bank.")
                .font(EarnlyFont.secondary).foregroundStyle(EarnlyColor.inkSecondary)
            if let error = model.satConsentError {
                Text(error).font(EarnlyFont.secondary).foregroundStyle(EarnlyColor.inkSecondary)
            }
            if model.satConsentEnabled && !model.satAIAvailable {
                Text("This build uses the offline practice bank.")
            } else if model.satConsentEnabled {
                switch model.satPrefetchState {
                case .loading: ProgressView("Preparing questions for a future session")
                case .fallback: Text("Online questions are unavailable. You can practice with the offline bank.")
                case .idle, .ready: EmptyView()
                }
            }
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
