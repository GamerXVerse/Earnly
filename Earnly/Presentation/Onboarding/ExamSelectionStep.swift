import SwiftUI

/// Screen 3: choose one or more exams with offline practice.
struct ExamSelectionStep: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        OnboardingPage(
            title: "What are you preparing for?",
            subtitle: "Choose as many as you like. You can change this later."
        ) {
            VStack(spacing: EarnlySpacing.sm) {
                ForEach([PreviewExam.sat, .psat, .act]) { exam in
                    EarnlySelectionRow(
                        title: exam.title,
                        subtitle: exam.subtitle,
                        isSelected: model.profile.selectedExams.contains(exam)
                    ) {
                        model.toggleExam(exam)
                    }
                }
                DisclosureGroup("AP subjects") {
                    ForEach(PreviewAPSubject.available) { subject in
                        EarnlySelectionRow(title: subject.rawValue, subtitle: nil,
                                           isSelected: model.profile.selectedAPSubjects.contains(subject)) {
                            model.toggleAPSubject(subject)
                        }
                    }
                }
            }
        }
    }

}

#if DEBUG
#Preview("Exam selection") {
    ExamSelectionStep()
        .environment(AppModel(service: DevelopmentScreenTimeService(), defaults: nil))
        .background(EarnlyColor.canvas)
}
#endif
