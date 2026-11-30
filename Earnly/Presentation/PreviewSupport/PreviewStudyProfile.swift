import EarnlySystems
import Foundation
import Observation

/// Exam choices presented by the frontend and mapped to the native study profile.
enum PreviewExam: String, CaseIterable, Identifiable, Hashable {
    case sat, psat, act, ap

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sat: return "SAT"
        case .psat: return "PSAT/NMSQT"
        case .act: return "ACT"
        case .ap: return "AP"
        }
    }

    var subtitle: String {
        switch self {
        case .sat: return "Math, Reading & Writing"
        case .psat: return "Math, Reading & Writing"
        case .act: return "English, Math, Reading, Science (optional on the ACT)"
        case .ap: return "Choose individual exams"
        }
    }
}

enum PreviewAPSubject: String, CaseIterable, Identifiable, Hashable {
    case calculusAB = "Calculus AB"
    case precalculus = "Precalculus"
    case computerScienceA = "Computer Science A"
    case biology = "Biology"
    case physics1 = "Physics 1"
    case chemistry = "Chemistry"
    case englishLanguage = "English Language"
    case psychology = "Psychology"
    case usHistory = "U.S. History"

    var id: String { rawValue }

    var systemCode: String {
        switch self {
        case .calculusAB: APSubject.calculusAB.rawValue
        case .precalculus: APSubject.precalculus.rawValue
        case .computerScienceA: APSubject.computerScienceA.rawValue
        case .biology: APSubject.biology.rawValue
        case .physics1: APSubject.physics1.rawValue
        case .chemistry: APSubject.chemistry.rawValue
        case .englishLanguage: "english-language"
        case .psychology: "psychology"
        case .usHistory: APSubject.usHistory.rawValue
        }
    }

    static let available = allCases.filter { ExamBank().isAvailable(.ap(subjectCode: $0.systemCode)) }
}

@Observable
final class PreviewStudyProfile {
    var selectedExams: Set<PreviewExam>
    var selectedAPSubjects: Set<PreviewAPSubject>

    init(
        selectedExams: Set<PreviewExam> = [],
        selectedAPSubjects: Set<PreviewAPSubject> = []
    ) {
        self.selectedExams = selectedExams
        self.selectedAPSubjects = selectedAPSubjects
    }

    static var sample: PreviewStudyProfile {
        PreviewStudyProfile(selectedExams: [.sat])
    }

    func toggle(_ exam: PreviewExam) {
        if selectedExams.contains(exam) {
            selectedExams.remove(exam)
            if exam == .ap { selectedAPSubjects.removeAll() }
        } else {
            selectedExams.insert(exam)
        }
    }

    func toggle(_ subject: PreviewAPSubject) {
        if selectedAPSubjects.contains(subject) {
            selectedAPSubjects.remove(subject)
            if selectedAPSubjects.isEmpty { selectedExams.remove(.ap) }
        } else {
            selectedAPSubjects.insert(subject)
            selectedExams.insert(.ap)
        }
    }

    var hasConcreteExam: Bool {
        supportedExamCount > 0
    }

    var supportedExamCount: Int {
        selectedExams.subtracting([.ap]).count + selectedAPSubjects.intersection(PreviewAPSubject.available).count
    }

    /// Ordered selections for display.
    var orderedExams: [PreviewExam] {
        PreviewExam.allCases.filter(selectedExams.contains)
    }

    var primaryExamTitle: String {
        guard let first = orderedExams.first else { return "No exam selected" }
        return "\(first.title) preparation"
    }

    var primaryExamSubtitle: String {
        guard let first = orderedExams.first else { return "Choose an exam to practice" }
        let extra = orderedExams.count - 1
        if first == .ap, !selectedAPSubjects.isEmpty {
            return selectedAPSubjects.map(\.rawValue).sorted().joined(separator: ", ")
        }
        return extra > 0 ? "\(first.subtitle) · +\(extra) more" : first.subtitle
    }

    var examSummary: String {
        let names = orderedExams.map { exam -> String in
            if exam == .ap, !selectedAPSubjects.isEmpty {
                return selectedAPSubjects.map { "AP \($0.rawValue)" }.sorted().joined(separator: ", ")
            }
            return exam.title
        }
        return names.isEmpty ? "None selected" : names.joined(separator: ", ")
    }
}
