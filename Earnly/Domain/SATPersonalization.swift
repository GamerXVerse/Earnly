import Foundation

public struct SATPerformance: Equatable, Sendable {
    public let domain: SATDomain
    public let skill: String?
    public internal(set) var answered = 0
    public internal(set) var correct = 0
}

public struct ExamPerformance: Equatable, Identifiable, Sendable {
    public let exam: ExamType
    public let section: String
    public let domain: String
    public let skill: String?
    public let answered: Int
    public let correct: Int

    public var id: String {
        [exam.bankCode, section, domain, skill ?? ""].joined(separator: "|")
    }
}

struct PracticeObservation: Sendable {
    let metadata: CurriculumTag
    let difficulty: QuestionDifficulty
    let attempt: QuestionAttempt
    let previouslyExposed: Bool
}

struct PracticeHistory {
    let exposures: [String: Date]
    let observations: [PracticeObservation]

    init(sessions: [PracticeSession], exam: ExamType = .sat) {
        var exposures: [String: Date] = [:]
        var observations: [PracticeObservation] = []
        for session in sessions.sorted(by: { $0.startedAt < $1.startedAt }) {
            let attempts = Dictionary(uniqueKeysWithValues: session.attempts.map { ($0.questionID, $0) })
            for question in session.questions where question.exam == exam {
                if let metadata = question.curriculum, let attempt = attempts[question.id] {
                    observations.append(.init(metadata: metadata, difficulty: question.difficulty, attempt: attempt,
                                              previouslyExposed: exposures[question.id] != nil))
                }
                exposures[question.id] = session.startedAt
            }
        }
        self.exposures = exposures
        self.observations = observations.sorted { $0.attempt.submittedAt > $1.attempt.submittedAt }
    }

    func performance(exam: ExamType) -> [ExamPerformance] {
        let sections = Dictionary(grouping: observations) { $0.metadata.section }
        return sections.keys.sorted().flatMap { section in
            let domains = Dictionary(grouping: sections[section, default: []]) { $0.metadata.domain }
            return domains.keys.sorted().flatMap { domain in
                let rows = domains[domain, default: []]
                func summary(_ rows: [PracticeObservation], skill: String? = nil) -> ExamPerformance {
                    .init(exam: exam, section: section, domain: domain, skill: skill,
                          answered: rows.count, correct: rows.filter { $0.attempt.isCorrect }.count)
                }
                let skills = Dictionary(grouping: rows) { $0.metadata.skill }
                return [summary(rows)] + skills.keys.sorted().map {
                    summary(skills[$0, default: []], skill: $0)
                }
            }
        }
    }

    private func accuracy(_ rows: [PracticeObservation]) -> Double {
        let window = Array(rows.prefix(12))
        return (2 + Double(window.filter { $0.attempt.isCorrect }.count)) / (4 + Double(window.count))
    }

    private func weakness(section: String, domain: String, skill: String) -> Double {
        let domainRows = observations.filter { $0.metadata.section == section && $0.metadata.domain == domain }
        let skillRows = domainRows.filter { $0.metadata.skill == skill }
        let recentMisses = Double(skillRows.prefix(3).filter { !$0.attempt.isCorrect }.count)
        return 1 - (0.65 * accuracy(skillRows) + 0.35 * accuracy(domainRows)) + recentMisses * 0.05
    }

    private func difficulty(section: String, domain: String, preferred: QuestionDifficulty?) -> QuestionDifficulty {
        if let preferred { return preferred }
        let rows = observations.filter { $0.metadata.section == section && $0.metadata.domain == domain }
        let intermediate = rows.filter { $0.difficulty == .intermediate }
        if intermediate.count >= 4 && accuracy(intermediate) >= 0.72 { return .advanced }
        if rows.count >= 4 && accuracy(rows) <= 0.35 { return .introductory }
        return .intermediate
    }

    func select(from local: [EarnlyQuestion], cached: [EarnlyQuestion], count: Int,
                preferred: QuestionDifficulty?) -> [EarnlyQuestion] {
        var pool = local + cached
        var selected: [EarnlyQuestion] = []
        var domains: [String: Int] = [:]
        var skills: [String: Int] = [:]
        var passages: [String: Int] = [:]
        var remainingAI = max(1, count / 3)
        var priorities: [String: Double] = [:]
        var weaknessBySkill: [String: Double] = [:]
        var difficultyByDomain: [String: QuestionDifficulty] = [:]
        for question in pool {
            guard let detail = question.curriculum else { continue }
            let domain = "\(detail.section)|\(detail.domain)"
            let skill = "\(domain)|\(detail.skill)"
            let targetDifficulty = difficultyByDomain[domain] ?? difficulty(
                section: detail.section, domain: detail.domain, preferred: preferred
            )
            difficultyByDomain[domain] = targetDifficulty
            let priority = weaknessBySkill[skill] ?? weakness(
                section: detail.section, domain: detail.domain, skill: detail.skill
            )
            weaknessBySkill[skill] = priority
            let bonus = preferred == nil ? 0.25 : 0.55
            priorities[question.id] = priority + (question.difficulty == targetDifficulty ? bonus : 0)
        }
        func score(_ question: EarnlyQuestion) -> Double {
            guard let detail = question.curriculum else { return 0 }
            let domain = "\(detail.section)|\(detail.domain)"
            let skill = "\(domain)|\(detail.skill)"
            let variety = Double(domains[domain, default: 0]) * 0.50 + Double(skills[skill, default: 0]) * 0.45
            let passagePenalty = question.passage.map { passages[$0, default: 0] > 0 ? 0.65 : 0 } ?? 0
            return priorities[question.id, default: 0] - variety - passagePenalty
                + (question.satMetadata?.provenance == .groqTemplate ? 0.15 : 0)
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
            if let detail = question.curriculum {
                let domain = "\(detail.section)|\(detail.domain)"
                domains[domain, default: 0] += 1
                skills["\(domain)|\(detail.skill)", default: 0] += 1
            }
            if let passage = question.passage { passages[passage, default: 0] += 1 }
            if question.satMetadata?.provenance == .groqTemplate { remainingAI -= 1 }
        }
        return selected
    }

    func recipeTargets(preferred: QuestionDifficulty?) -> [SATMathRecipe] {
        let ranked = SATMathRecipe.allCases.sorted {
            func priority(_ recipe: SATMathRecipe) -> Double {
                weakness(section: recipe.domain.section.rawValue, domain: recipe.domain.rawValue, skill: recipe.skill)
                    + (recipe.difficulty == difficulty(section: recipe.domain.section.rawValue,
                                                       domain: recipe.domain.rawValue, preferred: preferred) ? 0.15 : 0)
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
