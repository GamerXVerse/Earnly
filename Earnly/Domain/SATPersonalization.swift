import Foundation

public struct SATPerformance: Equatable, Sendable {
    public let domain: SATDomain
    public let skill: String?
    public internal(set) var answered = 0
    public internal(set) var correct = 0
}

struct SATObservation: Sendable {
    let metadata: SATMetadata
    let difficulty: QuestionDifficulty
    let attempt: QuestionAttempt
    let previouslyExposed: Bool
}

struct SATPracticeHistory {
    let exposures: [String: Date]
    let observations: [SATObservation]

    init(sessions: [PracticeSession]) {
        var exposures: [String: Date] = [:]
        var observations: [SATObservation] = []
        for session in sessions.sorted(by: { $0.startedAt < $1.startedAt }) {
            let attempts = Dictionary(uniqueKeysWithValues: session.attempts.map { ($0.questionID, $0) })
            for question in session.questions {
                if let metadata = question.satMetadata, let attempt = attempts[question.id] {
                    observations.append(.init(metadata: metadata, difficulty: question.difficulty, attempt: attempt,
                                              previouslyExposed: exposures[question.id] != nil))
                }
                exposures[question.id] = session.startedAt
            }
        }
        self.exposures = exposures
        self.observations = observations.sorted { $0.attempt.submittedAt > $1.attempt.submittedAt }
    }

    var performance: [SATPerformance] {
        var result: [SATPerformance] = []
        for domain in SATDomain.allCases {
            let rows = observations.filter { $0.metadata.domain == domain }
            guard !rows.isEmpty else { continue }
            result.append(summary(rows, domain: domain, skill: nil))
            for (skill, attempts) in Dictionary(grouping: rows, by: { $0.metadata.skill }).sorted(by: { $0.key < $1.key }) {
                result.append(summary(attempts, domain: domain, skill: skill))
            }
        }
        return result
    }

    private func summary(_ rows: [SATObservation], domain: SATDomain, skill: String?) -> SATPerformance {
        .init(domain: domain, skill: skill, answered: rows.count, correct: rows.filter { $0.attempt.isCorrect }.count)
    }

    private func accuracy(_ rows: [SATObservation]) -> Double {
        let window = Array(rows.prefix(12))
        return (2 + Double(window.filter { $0.attempt.isCorrect }.count)) / (4 + Double(window.count))
    }

    private func weakness(domain: SATDomain, skill: String) -> Double {
        let domainRows = observations.filter { $0.metadata.domain == domain }
        let skillRows = domainRows.filter { $0.metadata.skill == skill }
        let recentMisses = Double(skillRows.prefix(3).filter { !$0.attempt.isCorrect }.count)
        return 1 - (0.65 * accuracy(skillRows) + 0.35 * accuracy(domainRows)) + recentMisses * 0.05
    }

    private func difficulty(for domain: SATDomain, preferred: QuestionDifficulty?) -> QuestionDifficulty {
        if let preferred { return preferred }
        let rows = observations.filter { $0.metadata.domain == domain }
        let intermediate = rows.filter { $0.difficulty == .intermediate }
        if intermediate.count >= 4 && accuracy(intermediate) >= 0.72 { return .advanced }
        if rows.count >= 4 && accuracy(rows) <= 0.35 { return .introductory }
        return .intermediate
    }

    func select(from local: [EarnlyQuestion], cached: [EarnlyQuestion], count: Int,
                preferred: QuestionDifficulty?) -> [EarnlyQuestion] {
        var pool = local + cached
        var selected: [EarnlyQuestion] = []
        var domains: [SATDomain: Int] = [:]
        var skills: [String: Int] = [:]
        var remainingAI = max(1, count / 3)
        let priorities = Dictionary(uniqueKeysWithValues: pool.map { question in
            (question.id, question.satMetadata.map { detail in
                weakness(domain: detail.domain, skill: detail.skill)
                    + (question.difficulty == difficulty(for: detail.domain, preferred: preferred) ? 0.25 : 0)
            } ?? 0)
        })
        func score(_ question: EarnlyQuestion) -> Double {
            guard let detail = question.satMetadata else { return 0 }
            let variety = Double(domains[detail.domain, default: 0]) * 0.50 + Double(skills[detail.skill, default: 0]) * 0.45
            return priorities[question.id, default: 0] - variety + (detail.provenance == .groqTemplate ? 0.15 : 0)
        }

        while selected.count < count {
            let available = pool.indices.filter { remainingAI > 0 || pool[$0].satMetadata?.provenance != .groqTemplate }
            guard let index = available.max(by: { left, right in
                let lhs = pool[left], rhs = pool[right]
                switch (exposures[lhs.id], exposures[rhs.id]) {
                case (.some, nil): return true
                case (nil, .some): return false
                case let (.some(a), .some(b)) where a != b: return a > b
                default: return score(lhs) < score(rhs)
                }
            }) else { break }
            let question = pool.remove(at: index)
            selected.append(question)
            if let detail = question.satMetadata {
                domains[detail.domain, default: 0] += 1
                skills[detail.skill, default: 0] += 1
                if detail.provenance == .groqTemplate { remainingAI -= 1 }
            }
        }
        return selected
    }

    func recipeTargets(preferred: QuestionDifficulty?) -> [SATMathRecipe] {
        let ranked = SATMathRecipe.allCases.sorted {
            func priority(_ recipe: SATMathRecipe) -> Double {
                weakness(domain: recipe.domain, skill: recipe.skill)
                    + (recipe.difficulty == difficulty(for: recipe.domain, preferred: preferred) ? 0.15 : 0)
            }
            return priority($0) > priority($1)
        }
        var chosen: [SATMathRecipe] = []
        for recipe in ranked where !chosen.contains(where: { $0.domain == recipe.domain }) {
            chosen.append(recipe)
            if chosen.count == 3 { break }
        }
        return chosen
    }
}

public struct SATGenerationPlan: Sendable {
    public let consentID: UUID
    public let recipes: [SATMathRecipe]
}
