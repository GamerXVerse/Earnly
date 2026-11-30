import EarnlySystems
import Foundation

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let subjects = Array(CommandLine.arguments.dropFirst(2))
let bank = try ExamBank.loadBundled()
let report = try bank.validationReport()
var completed: [String: Int] = [:]
for subject in subjects {
    let exam: ExamType
    switch subject {
    case "sat": exam = .sat
    case "psat": exam = .psat
    case "act": exam = .act
    default: exam = .ap(subjectCode: subject)
    }
    let file = directory.appendingPathComponent(subject + ".json")
    let system = try EarnlySystem(fileURL: file, questions: bank, provenance: .simulated)
    try await system.saveStudyProfile(.init(exams: [exam]))
    let session = try await system.startPractice()
    guard session.questions.count == 10, session.questions.allSatisfy({ $0.exam == exam }),
          await system.satGenerationPlan() == nil else {
        fatalError("Could not start an isolated offline AP session for \(subject)")
    }
    let reopened = try EarnlySystem(fileURL: file, questions: bank, provenance: .simulated)
    let restored = try await reopened.startPractice()
    guard restored == session else { fatalError("Snapshot did not restore for \(subject)") }
    for question in restored.questions {
        _ = try await reopened.submitAnswer(sessionID: restored.id, questionID: question.id,
                                             answerID: question.correctAnswerID)
    }
    let dashboard = await reopened.dashboard()
    guard dashboard.bankedSeconds == 600, dashboard.correctAnswers == 10,
          Set(dashboard.examPerformance.map(\.exam)) == [exam] else {
        fatalError("Invalid reward or exam-scoped progress for \(subject)")
    }
    let followup = try await reopened.startPractice()
    guard followup.questions.allSatisfy({ $0.exam == exam }),
          Set(followup.questions.map(\.id)).isDisjoint(with: session.questions.map(\.id)) else {
        fatalError("Unexpected repeat or mixed exam for \(subject)")
    }
    completed[subject] = session.questions.count
}
struct Result: Encodable {
    let catalog: ExamBank.Report
    let offlineSessionResults: [String: Int]
}
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys]
FileHandle.standardOutput.write(try encoder.encode(Result(catalog: report, offlineSessionResults: completed)))
