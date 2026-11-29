import Foundation

public enum SATDomain: String, Codable, CaseIterable, Sendable {
    case informationAndIdeas = "Information and Ideas"
    case craftAndStructure = "Craft and Structure"
    case expressionOfIdeas = "Expression of Ideas"
    case conventions = "Standard English Conventions"
    case algebra = "Algebra"
    case advancedMath = "Advanced Math"
    case dataAnalysis = "Problem-Solving and Data Analysis"
    case geometry = "Geometry and Trigonometry"
}

public enum SATSection: String, Codable, Sendable { case readingAndWriting = "Reading and Writing", math = "Math" }
public enum SATProvenance: String, Codable, Sendable { case original, groqTemplate }

public struct SATMetadata: Codable, Equatable, Sendable {
    public let section: SATSection
    public let domain: SATDomain
    public let skill: String
    public let provenance: SATProvenance
}

extension SATDomain {
    var section: SATSection {
        switch self {
        case .informationAndIdeas, .craftAndStructure, .expressionOfIdeas, .conventions: .readingAndWriting
        case .algebra, .advancedMath, .dataAnalysis, .geometry: .math
        }
    }
}

extension EarnlyQuestion {
    var isValidSATItem: Bool {
        guard exam == .sat, let metadata = satMetadata, metadata.section == metadata.domain.section,
              !metadata.skill.isEmpty, !explanation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              options.count == 4, Set(options.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).count == 4,
              options.allSatisfy({ !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
              stem.filter({ $0 == "(" }).count == stem.filter({ $0 == ")" }).count else { return false }
        if metadata.section == .readingAndWriting {
            return metadata.provenance == .original && (passage?.count ?? 0) >= 45
        }
        return passage == nil
    }
}

public struct SATCatalog: QuestionProviding {
    public init() {}

    public static let bank = (SATReadingBank.questions + SATMathRecipe.allCases.flatMap { recipe in
        recipe.bundledOperands.map { value in recipe.render(a: value, b: value % 5 + 2, provenance: .original) }
    }).filter(\.isValid)

    public func questions(for profile: StudyProfile, count: Int) throws -> [EarnlyQuestion] {
        guard count > 0 else { throw PolicyError.invalidQuestionCount }
        let exams = profile.exams.isEmpty ? [.sat] : profile.exams
        var matching = exams.contains(.sat) ? Self.bank : []
        if exams != [.sat] {
            matching += try DemoQuestions().questions(for: profile, count: Int.max).filter { $0.exam != .sat }
        }
        let preferred = matching.filter { $0.difficulty == profile.preferredDifficulty }
        return Array((preferred + matching.filter { $0.difficulty != profile.preferredDifficulty }).prefix(count))
    }

    static func item(id: String, domain: SATDomain, skill: String, difficulty: QuestionDifficulty,
                     passage: String? = nil, stem: String, answers: [String], explanation: String,
                     position: Int, provenance: SATProvenance = .original) -> EarnlyQuestion {
        var rotated = Array(answers.dropFirst())
        rotated.insert(answers[0], at: position)
        return EarnlyQuestion(id: id, exam: .sat, topic: skill, difficulty: difficulty, stem: stem,
                              options: rotated.enumerated().map { .init(id: String($0.offset), text: $0.element) },
                              correctAnswerID: String(position), explanation: explanation,
                              satMetadata: .init(section: domain.section, domain: domain, skill: skill, provenance: provenance),
                              passage: passage)
    }
}

/// The provider supplies bounded integer operands only. The reviewed renderer owns all text,
/// metadata, distractors, answer keys and explanations.
public enum SATMathRecipe: String, Codable, CaseIterable, Sendable {
    case linear, slope, system, evaluate, quadratic, exponential, percent, mean, probability, area, circle, similarity, trigonometry

    var bundledOperands: ClosedRange<Int> {
        switch self {
        case .similarity: 3...6
        case .trigonometry: 7...11
        default: 3...11
        }
    }

    var domain: SATDomain {
        switch self {
        case .linear, .slope, .system: .algebra
        case .evaluate, .quadratic, .exponential: .advancedMath
        case .percent, .mean, .probability: .dataAnalysis
        case .area, .circle, .similarity, .trigonometry: .geometry
        }
    }

    var skill: String {
        switch self {
        case .linear: "Linear equations"
        case .slope: "Linear functions"
        case .system: "Systems of equations"
        case .evaluate: "Nonlinear functions"
        case .quadratic: "Nonlinear equations"
        case .exponential: "Exponential functions"
        case .percent: "Percentages"
        case .mean: "Statistics"
        case .probability: "Conditional probability"
        case .area: "Area and volume"
        case .circle: "Circles"
        case .similarity: "Similar triangles"
        case .trigonometry: "Right triangle trigonometry"
        }
    }

    var difficulty: QuestionDifficulty {
        switch self {
        case .linear, .evaluate, .percent, .area: .introductory
        case .slope, .quadratic, .mean, .circle: .intermediate
        case .system, .exponential, .probability, .similarity, .trigonometry: .advanced
        }
    }

    func render(a: Int, b: Int, provenance: SATProvenance) -> EarnlyQuestion {
        let stem: String
        let explanation: String
        let answers: [String]
        switch self {
        case .linear:
            let total = a * b + b
            stem = "A studio charges a one-time booking fee of $\(b) and $\(a) per hour. A booking costs $\(total). How many hours were booked?"
            explanation = "Subtract the booking fee to get $\(a * b) in hourly charges. Divide by $\(a) per hour to get \(b) hours."
            answers = nearby(b)
        case .slope:
            stem = "A linear function f satisfies f(\(a)) = \(b) and f(\(a + 3)) = \(b + 3 * a). What is f(\(a + 5))?"
            explanation = "The input increases by 3 while the output increases by \(3 * a), so the slope is \(a). Five steps from the first input give \(b) + 5(\(a)) = \(b + 5 * a)."
            answers = nearby(b + 5 * a)
        case .system:
            stem = "A workshop sells \(a + b) kits. A basic kit costs $\(a), and a deluxe kit costs $\(a + 3). Sales total $\(a * (a + b) + 3 * b). How many basic kits were sold?"
            explanation = "If every kit were basic, sales would total $\(a * (a + b)). The extra $\(3 * b) comes from $3 per deluxe kit, so there were \(b) deluxe kits and \(a + b) − \(b) = \(a) basic kits."
            answers = nearby(a)
        case .evaluate:
            stem = "Let g(x) = x² + \(b)x. What is g(−\(a))?"
            let result = a * a - a * b
            explanation = "Squaring −\(a) gives \(a * a). The linear term is −\(a * b), so the sum is \(result)."
            answers = nearby(result)
        case .quadratic:
            let sum = a + b
            stem = "One root of x² − \(sum)x + k = 0 is \(a). What is k?"
            explanation = "Substitute \(a) into the equation to get \(a * a) − \(sum * a) + k = 0. Solving gives k = \(a * b)."
            answers = nearby(a * b)
        case .exponential:
            let total = a * b * 8
            stem = "A culture doubles every \(b) hours. At time t = \(b) hours there are \(a * b) units. How many units were present \(4 * b) hours after t = 0?"
            explanation = "From hour \(b) to hour \(4 * b), three doubling periods pass. The amount is \(a * b) × 2³ = \(total)."
            answers = [total, total / 2, total / 4, total * 2].map(String.init)
        case .percent:
            stem = "A library counted \(100 * a) loans in April and \(100 * a + a * b) in May. By what percent did loans increase?"
            explanation = "The increase was \(a * b) loans. Divide by the April total of \(100 * a) and multiply by 100 to get \(b)%."
            answers = nearby(b).map { $0 + "%" }
        case .mean:
            stem = "The mean of \(a) readings is \(b). After adding one reading, the mean becomes \(b + 2). What was the added reading?"
            let result = b + 2 * (a + 1)
            explanation = "The new total is \((a + 1) * (b + 2)), and the old total is \(a * b). Their difference is \(result)."
            answers = nearby(result)
        case .probability:
            stem = "A shelf has \(a) hardcover novels, \(b) hardcover biographies, and \(a + b) paperback novels. A randomly selected book is known to be hardcover. What is the probability it is a biography?"
            explanation = "Only the \(a + b) hardcover books are possible. Of these, \(b) are biographies, giving \(b)/\(a + b)."
            answers = [b, b + 1, b - 1, b - 2].map { "\($0)/\(a + b)" }
        case .area:
            stem = "A rectangular tray is \(a) inches wide, \(b) inches long, and 2 inches deep. What is its interior volume in cubic inches if these are its interior dimensions?"
            explanation = "Multiply the three interior dimensions to get \(a) × \(b) × 2 = \(a * b * 2) cubic inches."
            answers = nearby(a * b * 2)
        case .circle:
            stem = "A circular seal has circumference \(2 * a * b)π millimeters. What is its area in square millimeters?"
            let radius = a * b
            explanation = "Divide the circumference by 2π to get radius \(radius). The area is π times the square of that radius, or \(radius * radius)π."
            answers = nearby(radius * radius).map { $0 + "π" }
        case .similarity:
            stem = "Two similar triangles have corresponding sides of lengths \(a) and \(a * b). The smaller triangle has area \(a + b). What is the area of the larger triangle?"
            let area = (a + b) * b * b
            explanation = "The side scale factor is \(b), so the area scale factor is \(b)². Multiply the smaller area by \(b * b) to get \(area)."
            answers = [area, (a + b) * b, area + b, area * b].map(String.init)
        case .trigonometry:
            stem = "In a right triangle, the legs adjacent and opposite to angle θ measure \(a) and \(a * b), respectively. A second right triangle has an angle congruent to θ with an opposite leg of length \(b * (a + b)). What is the length of the adjacent leg in the second triangle?"
            explanation = "The tangent of θ is opposite divided by adjacent, or \(a * b)/\(a) = \(b). In the second triangle, divide the opposite leg, \(b * (a + b)), by \(b) to get \(a + b)."
            answers = nearby(a + b)
        }
        return SATCatalog.item(id: "sat-\(rawValue)-\(a)-\(b)", domain: domain, skill: skill, difficulty: difficulty,
                               stem: stem, answers: answers, explanation: explanation,
                               position: (a + b) % 4, provenance: provenance)
    }

    private func nearby(_ answer: Int) -> [String] {
        [answer, answer + 1, answer - 1, answer + 2].map(String.init)
    }
}

public struct SATMathCandidate: Codable, Equatable, Sendable {
    public let recipe: SATMathRecipe
    public let a: Int
    public let b: Int

    public init(recipe: SATMathRecipe, a: Int, b: Int) {
        self.recipe = recipe
        self.a = a
        self.b = b
    }

    var validatedQuestion: EarnlyQuestion? {
        guard (12...40).contains(a), (12...40).contains(b) else { return nil }
        let item = recipe.render(a: a, b: b, provenance: .groqTemplate)
        return item.isValid ? item : nil
    }
}
