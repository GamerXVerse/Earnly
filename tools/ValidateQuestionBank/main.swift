import EarnlySystems
import Foundation

do {
    let start = ContinuousClock.now
    let bank = try ExamBank.loadBundled()
    let loadDuration = start.duration(to: .now)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    if CommandLine.arguments.contains("--export-catalog") {
        // Authoring tools compare candidate content against every loaded item, including legacy templates.
        FileHandle.standardOutput.write(try encoder.encode(bank.questions.sorted { $0.id < $1.id }))
        exit(0)
    }
    let report = try bank.validationReport()
    FileHandle.standardOutput.write(try encoder.encode(report))
    FileHandle.standardOutput.write(Data("\n".utf8))
    FileHandle.standardError.write(Data("Loaded \(report.total) questions in \(loadDuration)\n".utf8))
} catch {
    FileHandle.standardError.write(Data("Question bank validation failed: \(error)\n".utf8))
    exit(1)
}
