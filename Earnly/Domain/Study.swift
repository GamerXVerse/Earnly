import Foundation

/// AP uses a stable catalog code so subject additions require no schema change.
public enum ExamType: Codable, Hashable, Sendable {
    case sat
    case psat
    case act
    case ap(subjectCode: String)

    public var title: String {
        switch self {
        case .sat: "SAT"
        case .psat: "PSAT/NMSQT"
        case .act: "ACT"
        case .ap(let code): "AP \(APSubject(rawValue: code)?.title ?? code)"
        }
    }

    public var bankCode: String {
        switch self {
        case .sat: "sat"
        case .psat: "psat"
        case .act: "act"
        case .ap(let code): "ap:\(code)"
        }
    }

    init?(bankCode: String) {
        switch bankCode {
        case "sat": self = .sat
        case "psat": self = .psat
        case "act": self = .act
        default:
            guard bankCode.range(of: "^ap:[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil else { return nil }
            self = .ap(subjectCode: String(bankCode.dropFirst(3)))
        }
    }
}

public enum APSubject: String, CaseIterable, Sendable {
    case calculusAB = "calculus-ab"
    case precalculus
    case computerScienceA = "computer-science-a"
    case biology
    case physics1 = "physics-1"
    case chemistry
    case usHistory = "us-history"

    public var title: String {
        switch self {
        case .calculusAB: "Calculus AB"
        case .precalculus: "Precalculus"
        case .computerScienceA: "Computer Science A"
        case .biology: "Biology"
        case .physics1: "Physics 1"
        case .chemistry: "Chemistry"
        case .usHistory: "U.S. History"
        }
    }
}

/// An empty set means the learner has yet to choose an exam.
public struct StudyProfile: Codable, Equatable, Sendable {
    public var exams: Set<ExamType>
    public var preferredDifficulty: QuestionDifficulty?

    public init(exams: Set<ExamType> = [], preferredDifficulty: QuestionDifficulty? = nil) {
        self.exams = exams
        self.preferredDifficulty = preferredDifficulty
    }
}

public enum InitialAllowance: Int, Codable, CaseIterable, Sendable {
    case one = 1
    case five = 5
    case ten = 10
    case fifteen = 15
}

public enum PolicyError: Error, Equatable, Sendable {
    case invalidQuestionCount
    case invalidRewardMinutes
}

/// Independent values. The same validation applies to user input and persisted data.
public struct ScreenTimePolicy: Codable, Equatable, Sendable {
    public static let standard = ScreenTimePolicy()

    public let initialAllowance: InitialAllowance
    public let requiredQuestions: Int
    public let rewardedMinutes: Int
    public let isEnabled: Bool

    private init() {
        initialAllowance = .ten
        requiredQuestions = 10
        rewardedMinutes = 10
        isEnabled = true
    }

    public init(
        initialAllowance: InitialAllowance = .ten,
        requiredQuestions: Int = 10,
        rewardedMinutes: Int = 10,
        isEnabled: Bool = true
    ) throws {
        guard requiredQuestions > 0 else { throw PolicyError.invalidQuestionCount }
        guard (1...(Int.max / 60)).contains(rewardedMinutes) else { throw PolicyError.invalidRewardMinutes }
        self.initialAllowance = initialAllowance
        self.requiredQuestions = requiredQuestions
        self.rewardedMinutes = rewardedMinutes
        self.isEnabled = isEnabled
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            initialAllowance: fields.decode(InitialAllowance.self, forKey: .initialAllowance),
            requiredQuestions: fields.decode(Int.self, forKey: .requiredQuestions),
            rewardedMinutes: fields.decode(Int.self, forKey: .rewardedMinutes),
            isEnabled: fields.decode(Bool.self, forKey: .isEnabled)
        )
    }
}

public enum QuestionDifficulty: String, Codable, CaseIterable, Sendable {
    case introductory, intermediate, advanced
}

public struct AnswerOption: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

/// Question identifiers are stable within the catalog. Each question has unique options
/// and its answer key must identify one of those options.
public struct EarnlyQuestion: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let exam: ExamType
    public let topic: String
    public let difficulty: QuestionDifficulty
    public let stem: String
    public let options: [AnswerOption]
    public let correctAnswerID: AnswerOption.ID
    public let explanation: String
    public let satMetadata: SATMetadata?
    public let passage: String?
    public let content: QuestionContent?
    public let exhibit: QuestionExhibit?

    public var curriculum: CurriculumTag? {
        if let content { return content.curriculum }
        return satMetadata.map { .init(section: $0.section.rawValue, domain: $0.domain.rawValue, skill: $0.skill) }
    }

    public init(
        id: String, exam: ExamType, topic: String, difficulty: QuestionDifficulty,
        stem: String, options: [AnswerOption], correctAnswerID: AnswerOption.ID, explanation: String,
        satMetadata: SATMetadata? = nil, passage: String? = nil,
        content: QuestionContent? = nil, exhibit: QuestionExhibit? = nil
    ) {
        self.id = id
        self.exam = exam
        self.topic = topic
        self.difficulty = difficulty
        self.stem = stem
        self.options = options
        self.correctAnswerID = correctAnswerID
        self.explanation = explanation
        self.satMetadata = satMetadata
        self.passage = passage
        self.content = content
        self.exhibit = exhibit
    }

    var isValid: Bool {
        !id.isEmpty && !stem.isEmpty && options.count >= 2
            && Set(options.map(\.id)).count == options.count
            && options.contains { $0.id == correctAnswerID }
            && (satMetadata == nil || isValidSATItem)
            && (content == nil || content?.curriculum.isValid == true)
            && (exhibit == nil || exhibit?.isValid == true)
    }
}
