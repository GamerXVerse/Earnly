import Foundation
import Testing
@testable import EarnlySystems

struct SATPersonalizationTests {
    @Test func catalogHasBalancedCoverageAndUniqueCompleteItems() {
        let bank = SATCatalog.bank
        #expect(bank.count == 204)
        #expect(Set(bank.map(\.id)).count == bank.count)
        #expect(Set(bank.map { [$0.passage ?? "", $0.stem] }).count == bank.count)
        for domain in SATDomain.allCases {
            let items = bank.filter { $0.satMetadata?.domain == domain }
            let expected = domain.section == .math ? 9 : 8
            for difficulty in QuestionDifficulty.allCases {
                #expect(items.filter { $0.difficulty == difficulty }.count == expected)
            }
            #expect(items.allSatisfy { $0.exam == .sat && $0.isValid && $0.satMetadata?.provenance == .original })
        }
    }

    @Test func validatesDistinctOptionsAndCorrectAnswerKey() throws {
        let item = try #require(SATCatalog.bank.first)
        let broken = EarnlyQuestion(id: item.id, exam: .sat, topic: item.topic, difficulty: item.difficulty,
                                    stem: item.stem, options: item.options, correctAnswerID: "missing",
                                    explanation: item.explanation, satMetadata: item.satMetadata, passage: item.passage)
        #expect(!broken.isValid)
        let options = item.options.enumerated().map { AnswerOption(id: String($0.offset), text: "Same answer") }
        let duplicate = EarnlyQuestion(id: item.id, exam: .sat, topic: item.topic, difficulty: item.difficulty,
                                       stem: item.stem, options: options, correctAnswerID: "0",
                                       explanation: item.explanation, satMetadata: item.satMetadata, passage: item.passage)
        #expect(!duplicate.isValid)
        #expect(item.isValid)
        #expect(SATMathCandidate(recipe: .quadratic, a: 41, b: 12).validatedQuestion == nil)
    }

    @Test(arguments: SATMathRecipe.allCases)
    func solverChecksEveryBundledAndAdmissibleGeneratedMathAnswer(recipe: SATMathRecipe) throws {
        for a in Array(recipe.bundledOperands) + Array(12...40) {
            let operands = a < 12 ? [a % 5 + 2] : Array(12...40)
            for b in operands {
                let question = recipe.render(a: a, b: b, provenance: .original)
                let answer = try #require(question.options.first { $0.id == question.correctAnswerID }?.text)
                let correct = independentlySolve(recipe, a, b)
                if answer != correct || !question.isValid
                    || question.options.filter({ $0.text == correct }).count != 1 {
                    Issue.record("Invalid question or incorrect answer for \(recipe) \(a), \(b)")
                    return
                }
            }
        }
    }

    private func independentlySolve(_ recipe: SATMathRecipe, _ a: Int, _ b: Int) -> String {
        switch recipe {
        case .linear:
            let total = a * b + b
            return String((0...40).first { b + a * $0 == total } ?? -1)
        case .slope:
            let values = stride(from: b, through: b + 6 * a, by: a)
            return String(Array(values)[5])
        case .system:
            let totalCount = a + b, totalValue = a * totalCount + 3 * b
            let basicKits = (0...totalCount).first { count in
                let basicSales = count * a
                let deluxeSales = (totalCount - count) * (a + 3)
                return basicSales + deluxeSales == totalValue
            }
            return String(basicKits ?? -1)
        case .evaluate: return String(Int(pow(Double(a), 2)) + b * -a)
        case .quadratic: return String(-a * (a - (a + b)))
        case .exponential: return String((0..<3).reduce(a * b) { units, _ in units + units })
        case .percent: return String(100 * (100 * a + a * b) / (100 * a) - 100) + "%"
        case .mean: return String((a + 1) * (b + 2) - a * b)
        case .probability: return "\(b)/\([a, b].reduce(0, +))"
        case .area: return String((0..<2).reduce(0) { result, _ in result + a * b })
        case .circle: return String(Int(pow(Double(a * b), 2))) + "π"
        case .similarity: return String((0..<b).reduce(0) { sum, _ in sum + b * (a + b) })
        case .trigonometry: return String(b * (a + b) * a / (a * b))
        }
    }

    @Test func prioritizesRecentMissesAndVariesDomains() throws {
        let date = Date(timeIntervalSince1970: 100)
        let local = SATCatalog.bank
        let nonlinear = local.filter { $0.topic == "Nonlinear equations" }
        let missed = Array(nonlinear.prefix(4))
        var previous = try PracticeSession(id: UUID(), startedAt: date, questions: missed,
                                           policy: .init(requiredQuestions: 4))
        for question in missed {
            let wrong = try #require(question.options.first { $0.id != question.correctAnswerID })
            try previous.submit(questionID: question.id, answerID: wrong.id, at: date, responseSeconds: 5)
        }
        let history = SATPracticeHistory(sessions: [previous])
        let selected = history.select(from: local, cached: [], count: 10, preferred: nil)
        #expect(selected.first?.topic == "Nonlinear equations")
        #expect(Set(selected.map(\.id)).isDisjoint(with: missed.map(\.id)))
        #expect(Set(selected.compactMap { $0.satMetadata?.domain }).count == 8)
        #expect(history.recipeTargets(preferred: nil).first == .quadratic)
        #expect(history.performance.first(where: { $0.domain == .advancedMath && $0.skill == nil })?.answered == 4)
    }

    @Test func recordsPriorExposureInAttemptHistory() throws {
        let item = try #require(SATCatalog.bank.first)
        let firstDate = Date(timeIntervalSince1970: 100)
        let secondDate = firstDate.addingTimeInterval(20)
        let policy = try ScreenTimePolicy(requiredQuestions: 1)
        var first = try PracticeSession(id: UUID(), startedAt: firstDate, questions: [item], policy: policy)
        var second = try PracticeSession(id: UUID(), startedAt: secondDate, questions: [item], policy: policy)
        try first.submit(questionID: item.id, answerID: item.correctAnswerID, at: firstDate, responseSeconds: 2.5)
        try second.submit(questionID: item.id, answerID: item.correctAnswerID, at: secondDate)
        let observations = SATPracticeHistory(sessions: [second, first]).observations
        #expect(observations.map(\.previouslyExposed) == [true, false])
        #expect(observations.last?.attempt.responseSeconds == 2.5)
    }

    @Test func differentInstallationsTargetTheirOwnWeaknesses() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let nonlinear = try await exerciseWeakness(.quadratic, at: directory.appending(path: "nonlinear.json"))
        let geometry = try await exerciseWeakness(.similarity, at: directory.appending(path: "geometry.json"))

        #expect(nonlinear.recipes.first == .quadratic)
        #expect(geometry.recipes.first == .similarity)
        #expect(Set(nonlinear.recipes) != Set(geometry.recipes))
        #expect(nonlinear.consentID != geometry.consentID)
    }

    private func exerciseWeakness(_ recipe: SATMathRecipe, at url: URL) async throws -> SATGenerationPlan {
        let questions = Array(SATCatalog.bank.filter { $0.satMetadata?.skill == recipe.skill }.prefix(4))
        let date = Date(timeIntervalSince1970: 100)
        var session = try PracticeSession(id: UUID(), startedAt: date, questions: questions,
                                           policy: .init(requiredQuestions: 4))
        for question in questions {
            let wrong = try #require(question.options.first { $0.id != question.correctAnswerID })
            try session.submit(questionID: question.id, answerID: wrong.id, at: date)
        }
        var state = LocalState()
        state.sessions[session.id] = session
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url)

        let system = try EarnlySystem(fileURL: url, provenance: .simulated)
        #expect(await system.satGenerationPlan() == nil)
        try await system.setSATConsent(true)
        let plan = try #require(await system.satGenerationPlan())
        let fixture = plan.recipes.map { SATMathCandidate(recipe: $0, a: 17, b: 13) }
        #expect(try await system.cacheSATCandidates(fixture, for: plan) == fixture.count)
        let next = try await system.startPractice()
        #expect(next.questions.contains {
            $0.satMetadata?.skill == recipe.skill && $0.satMetadata?.provenance == .groqTemplate
        })
        return plan
    }

    @Test func cacheConsentAndOfflineRewardSurviveRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "state.json")
        let system = try EarnlySystem(fileURL: url, provenance: .simulated)
        #expect(await system.satGenerationPlan() == nil)
        try await system.setSATConsent(true)
        let plan = try #require(await system.satGenerationPlan())
        let valid = plan.recipes.map { SATMathCandidate(recipe: $0, a: 17, b: 13) }
        let invalid = plan.recipes.map { SATMathCandidate(recipe: $0, a: 999, b: 13) }
        #expect(try await system.cacheSATCandidates(invalid, for: plan) == 0)
        #expect(try await system.cacheSATCandidates(valid, for: plan) == valid.count)
        #expect(try await system.cacheSATCandidates(valid, for: plan) == 0)
        let reopened = try EarnlySystem(fileURL: url, provenance: .simulated)
        let session = try await reopened.startPractice()
        #expect(session.questions.count == 10)
        #expect(session.questions.contains { $0.satMetadata?.provenance == .groqTemplate })
        for question in session.questions {
            _ = try await reopened.submitAnswer(sessionID: session.id, questionID: question.id,
                                                answerID: question.correctAnswerID, responseSeconds: 1.25)
        }
        let resumed = try EarnlySystem(fileURL: url, provenance: .simulated)
        #expect(try await resumed.session(id: session.id).attempts.allSatisfy { $0.responseSeconds == 1.25 })
        #expect(await resumed.dashboard().bankedSeconds == 600)
        #expect(await resumed.dashboard().satPerformance.filter { $0.skill == nil }.map(\.correct).reduce(0, +) == 10)
        try await resumed.setSATConsent(false)
        #expect(try await resumed.cacheSATCandidates(valid, for: plan) == 0)
        let offline = try await resumed.startPractice()
        #expect(offline.questions.count == 10)
        #expect(offline.questions.allSatisfy { $0.satMetadata?.provenance == .original })
        #expect(Set(offline.questions.map(\.id)).isDisjoint(with: session.questions.map(\.id)))
        #expect(await resumed.dashboard().bankedSeconds == 600)
    }

    @Test func upgradesAnInterruptedDemoSessionWithoutLosingTheReward() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "state.json")
        let old = try EarnlySystem(fileURL: url, questions: DemoQuestions(), provenance: .simulated)
        let session = try await old.startPractice()
        let first = try #require(session.questions.first)
        _ = try await old.submitAnswer(sessionID: session.id, questionID: first.id, answerID: first.correctAnswerID)
        let system = try EarnlySystem(fileURL: url, provenance: .simulated)
        #expect(try await system.startPractice().id == session.id)
        for question in session.questions.dropFirst() {
            _ = try await system.submitAnswer(sessionID: session.id, questionID: question.id, answerID: question.correctAnswerID)
        }
        #expect(await system.dashboard().bankedSeconds == 600)
        #expect(try await system.startPractice().questions.allSatisfy { $0.satMetadata != nil })
    }
}
