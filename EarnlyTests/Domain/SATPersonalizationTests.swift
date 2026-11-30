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
        let history = PracticeHistory(sessions: [previous])
        let selected = history.select(from: local, cached: [], count: 10, preferred: nil)
        #expect(selected.first?.topic == "Nonlinear equations")
        #expect(Set(selected.map(\.id)).isDisjoint(with: missed.map(\.id)))
        #expect(Set(selected.compactMap { $0.satMetadata?.domain }).count == 8)
        #expect(history.recipeTargets(preferred: nil).first == .quadratic)
        let summary = history.performance(exam: .sat)
        #expect(summary.first(where: { $0.domain == SATDomain.advancedMath.rawValue && $0.skill == nil })?.answered == 4)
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
        let observations = PracticeHistory(sessions: [second, first]).observations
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
        #expect(offline.questions.allSatisfy { $0.satMetadata?.provenance == .original || $0.content != nil })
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

struct ExpandedExamBankTests {
    @Test func bundledCoverageAndCurriculumValidate() throws {
        let bank = try ExamBank.loadBundled()
        let report = try bank.validationReport()
        #expect(report.total >= 350)
        #expect(report.exactDuplicates == 0)
        #expect(report.unexpectedNearDuplicates == 0)
        #expect(report.legacyTemplatePairs > 0)
        #expect(report.countsByReview["programmaticallyVerified", default: 0] > 108)
        for (exam, sections) in [(ExamType.sat, 2), (.psat, 2), (.act, 4)] {
            let items = try bank.questions(for: .init(exams: [exam]), count: Int.max)
            #expect(Set(items.compactMap(\.curriculum?.section)).count == sections)
            #expect(Set(items.map(\.difficulty)) == Set(QuestionDifficulty.allCases))
            #expect(items.allSatisfy { $0.exam == exam && $0.isValid })
        }
        #expect(bank.questions.contains { $0.id == "psat-01" })
        #expect(bank.questions.contains { $0.id == "act-02" })
        #expect(bank.questions.contains { $0.exhibit?.format == .barChart && $0.passage != nil })
        #expect(Set(SATCatalog.bank.map(\.id)).isSubset(of: Set(bank.questions.map(\.id))))
    }

    @Test(arguments: ["key", "exhibit", "duplicate"])
    func damagedResourceIsRejected(fault: String) throws {
        #expect(throws: ExamBankError.self) {
            try ExamBank.load { name in
                let data = try ExamBank.bundledResource(name)
                guard name == "act" else { return data }
                var payload = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                var rows = try #require(payload["questions"] as? [[String: Any]])
                switch fault {
                case "key": rows[0]["key"] = ((rows[0]["key"] as? Int ?? 0) + 1) % 4
                case "exhibit": rows[0]["exhibit"] = "missing"
                default:
                    var duplicate = rows[0]
                    duplicate["id"] = "act-duplicate"
                    rows.append(duplicate)
                }
                payload["questions"] = rows
                return try JSONSerialization.data(withJSONObject: payload)
            }
        }
    }

    @Test func rationalVerifierRechecksKeysUnitsAndEquivalentChoices() {
        #expect(MathVerification.matches("16/9 sqrt 6 *", answers: ["8 cm","3 cm","9 cm","4 cm"], key: 0, unit: "cm"))
        #expect(!MathVerification.matches("1 3 /", answers: ["1/3","2/6","3","4"], key: 0, unit: nil))
        #expect(!MathVerification.matches("1 0 /", answers: ["1","2","3","4"], key: 0, unit: nil))
        #expect(!MathVerification.matches("9 sqrt", answers: ["3 m","2 cm","4 cm","9 cm"], key: 0, unit: "cm"))
        #expect(MathVerification.matches("5 2 /", answers: ["2.5","−0.75","3/4","25"], key: 0, unit: nil))
        #expect(MathVerification.matches("-3 4 /", answers: ["2.5","−0.75","3/4","25"], key: 1, unit: nil))
        #expect(!MathVerification.matches("1 2 /", answers: ["0.5","1/2","3","4"], key: 0, unit: nil))
        #expect(!MathVerification.matches("1 2 /", answers: ["0.5","1.2.3","3","4"], key: 0, unit: nil))
        #expect(!MathVerification.matches("1 2 /", answers: [".5","2","3","4"], key: 0, unit: nil))
    }

    @Test func profilesAreExamScopedAndWeaknessAdjustsDifficulty() throws {
        let bank = try ExamBank.loadBundled()
        let pool = try bank.questions(for: .init(exams: [.psat]), count: Int.max)
        let act = try bank.questions(for: .init(exams: [.act]), count: Int.max)
        let algebra = pool.filter { $0.curriculum?.domain == "Algebra" && $0.difficulty == .intermediate }
        let geometry = pool.filter { $0.curriculum?.domain == "Geometry and Trigonometry" && $0.difficulty == .intermediate }
        let date = Date(timeIntervalSince1970: 500)
        func session(_ items: [EarnlyQuestion], correct: Bool) throws -> PracticeSession {
            let selected = Array(items.prefix(4))
            #expect(selected.count == 4)
            var session = try PracticeSession(id: UUID(), startedAt: date, questions: selected, policy: .init(requiredQuestions: 4))
            for item in selected {
                let wrong = try #require(item.options.first { $0.id != item.correctAnswerID })
                try session.submit(questionID: item.id, answerID: correct ? item.correctAnswerID : wrong.id, at: date)
            }
            return session
        }
        let algebraMisses = try session(algebra, correct: false)
        let geometryMisses = try session(geometry, correct: false)
        let mathStrength = try session(algebra, correct: true)
        let first = PracticeHistory(sessions: [algebraMisses], exam: .psat)
        let second = PracticeHistory(sessions: [geometryMisses], exam: .psat)
        let strong = PracticeHistory(sessions: [mathStrength], exam: .psat)
        let focusedAlgebra = pool.filter { $0.curriculum?.domain == "Algebra" }
        #expect(first.select(from: pool, cached: [], count: 1, preferred: nil).first?.curriculum?.domain == "Algebra")
        #expect(second.select(from: pool, cached: [], count: 1, preferred: nil).first?.curriculum?.domain == "Geometry and Trigonometry")
        #expect(first.select(from: focusedAlgebra, cached: [], count: 1, preferred: nil).first?.difficulty == .introductory)
        #expect(strong.select(from: focusedAlgebra, cached: [], count: 1, preferred: nil).first?.difficulty == .advanced)
        #expect(first.select(from: focusedAlgebra, cached: [], count: 1, preferred: .advanced).first?.difficulty == .advanced)
        let unrelated = PracticeHistory(sessions: [algebraMisses], exam: .act)
        let empty = PracticeHistory(sessions: [], exam: .act)
        #expect(unrelated.select(from: act, cached: [], count: 10, preferred: nil) ==
                empty.select(from: act, cached: [], count: 10, preferred: nil))
    }

    @Test func examRotationAndSnapshotRestorePreserveBankAndLegacyPreferences() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "learning.json")
        let system = try EarnlySystem(fileURL: url, provenance: .simulated)
        let exams: Set<ExamType> = [.sat, .psat, .act]
        try await system.saveStudyProfile(.init(exams: exams))
        var seen: Set<ExamType> = []
        for _ in exams {
            let session = try await system.startPractice()
            let exam = try #require(session.questions.first?.exam)
            #expect(seen.insert(exam).inserted)
            #expect(Set(session.questions.map(\.exam)) == [exam])
            for item in session.questions {
                _ = try await system.submitAnswer(sessionID: session.id, questionID: item.id, answerID: item.correctAnswerID)
            }
        }
        let legacyAP: Set<ExamType> = [.ap(subjectCode: "statistics")]
        try await system.saveStudyProfile(.init(exams: legacyAP))
        let fallback = try await system.startPractice()
        #expect(fallback.questions.allSatisfy { $0.exam == .sat })
        let reopened = try EarnlySystem(fileURL: url, provenance: .simulated)
        #expect(try await reopened.startPractice() == fallback)
        #expect(await reopened.studyProfile().exams == legacyAP)
        #expect(await reopened.dashboard().bankedSeconds == 1_800)
        #expect(Set(await reopened.dashboard().examPerformance.map(\.exam)) == exams)
    }

    @Test func aptitudesAndExposureStayWithinEachAPSubject() throws {
        let bank = try ExamBank.loadBundled()
        let physics: ExamType = .ap(subjectCode: "physics-1")
        let chemistry: ExamType = .ap(subjectCode: "chemistry")
        let pool = try bank.questions(for: .init(exams: [physics]), count: Int.max)
        let picked = try #require(pool.first)
        let date = Date(timeIntervalSince1970: 600)
        var session = try PracticeSession(id: UUID(), startedAt: date, questions: [picked], policy: .init(requiredQuestions: 1))
        try session.submit(questionID: picked.id, answerID: picked.correctAnswerID, at: date)

        let physicsHistory = PracticeHistory(sessions: [session], exam: physics)
        let chemistryHistory = PracticeHistory(sessions: [session], exam: chemistry)
        #expect(physicsHistory.performance(exam: physics).contains { $0.answered == 1 })
        #expect(chemistryHistory.performance(exam: chemistry).isEmpty)
        #expect(!physicsHistory.select(from: pool, cached: [], count: 10, preferred: nil).contains(picked))
        #expect(chemistryHistory.exposures.isEmpty)
    }
}
