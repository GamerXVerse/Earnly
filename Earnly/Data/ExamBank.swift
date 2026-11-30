import Foundation

public enum ExamBankError: Error, CustomStringConvertible, Sendable {
    case invalid(String)

    public var description: String {
        switch self { case .invalid(let diagnostic): diagnostic }
    }
}

public struct ExamBank: QuestionProviding {
    public struct Report: Codable, Sendable {
        public let schemaVersion: Int
        public let total: Int
        public let countsByExam: [String: Int]
        public let countsBySection: [String: Int]
        public let countsByDomain: [String: Int]
        public let countsBySkill: [String: Int]
        public let countsByDifficulty: [String: Int]
        public let countsByReview: [String: Int]
        public let legacyTemplatePairs: Int
        public let exactDuplicates: Int
        public let unexpectedNearDuplicates: Int
        public let sessionMinimum: Int
        public let rejectedItems: Int
        public let educatorReviewed: Int
    }

    private struct Manifest: Decodable {
        let schemaVersion: Int
        let exams: [String: ExamCurriculum]
    }

    private struct ExamCurriculum: Decodable {
        let file: String
        let skills: [String: CurriculumTag]
    }

    private struct Resource: Decodable {
        let version: Int
        let passages: [String: String]
        let exhibits: [String: QuestionExhibit]
        let questions: [Record]
    }

    private struct Record: Decodable {
        struct JavaProof: Decodable { let mode: String }

        let id: String
        let skill: String
        let difficulty: QuestionDifficulty
        let stem: String
        let options: [String]
        let key: Int
        let explanation: String
        let passage: String?
        let exhibit: String?
        let calculation: String?
        let unit: String?
        let provenance: QuestionContent.Provenance?
        let calculator: QuestionContent.Calculator?
        let source: URL?
        let sources: [URL]?
        let java: JavaProof?
    }

    static let supportedExams: [ExamType] = [.sat, .psat, .act]
    private static let actDomains: [String: Set<String>] = [
        "English": ["Production of Writing", "Knowledge of Language", "Conventions of Standard English"],
        "Mathematics": ["Number and Quantity", "Algebra", "Functions", "Geometry", "Statistics and Probability", "Integrating Essential Skills"],
        "Reading": ["Key Ideas and Details", "Craft and Structure", "Integration of Knowledge and Ideas"],
        "Science": ["Interpretation of Data", "Scientific Investigation", "Evaluating Scientific Arguments and Models with Evidence"],
    ]
    static let bundled: Result<ExamBank, any Error> = Result { try loadBundled() }
    private let pools: [ExamType: [EarnlyQuestion]]
    public var questions: [EarnlyQuestion] { pools.values.flatMap { $0 } }

    public func isAvailable(_ exam: ExamType) -> Bool {
        (pools[exam]?.count ?? 0) >= ScreenTimePolicy.standard.requiredQuestions
    }

    private init(pools: [ExamType: [EarnlyQuestion]]) { self.pools = pools }

    public init() {
        // Preserve the preexisting SAT bank if a resource fails to load. CI treats
        // an invalid resource as an error and the fallback remains usable offline.
        self = (try? Self.bundled.get()) ?? .init(pools: [.sat: SATCatalog.bank])
    }

    public static func loadBundled() throws -> ExamBank {
        try load(resource: bundledResource)
    }

    static func bundledResource(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw ExamBankError.invalid("Missing resource: \(name).json")
        }
        return try Data(contentsOf: url)
    }

    public static func load(resource: (String) throws -> Data) throws -> ExamBank {
        let decoder = JSONDecoder()
        let manifest = try decoder.decode(Manifest.self, from: resource("curriculum"))
        guard manifest.schemaVersion == 1 else { throw ExamBankError.invalid("Unsupported exam bank schema") }
        var pools: [ExamType: [EarnlyQuestion]] = [.sat: SATCatalog.bank]
        for (code, curriculum) in manifest.exams.sorted(by: { $0.key < $1.key }) {
            guard let exam = ExamType(bankCode: code), curriculum.file == code.replacingOccurrences(of: ":", with: "-"),
                  !curriculum.skills.isEmpty, curriculum.skills.values.allSatisfy({ matches($0, exam: exam) }) else {
                throw ExamBankError.invalid("Invalid curriculum for \(code)")
            }
            let bank = try decoder.decode(Resource.self, from: resource(curriculum.file))
            guard bank.version > 0, !bank.questions.isEmpty,
                  bank.passages.values.allSatisfy({ $0.count >= 35 }),
                  bank.exhibits.values.allSatisfy(\.isValid),
                  Set(bank.questions.compactMap(\.passage)) == Set(bank.passages.keys),
                  Set(bank.questions.compactMap(\.exhibit)) == Set(bank.exhibits.keys),
                  Set(bank.questions.map(\.skill)) == Set(curriculum.skills.keys) else {
                throw ExamBankError.invalid("Invalid version, references or curriculum coverage in \(code)")
            }
            pools[exam, default: []] += try bank.questions.map {
                try question($0, in: bank, exam: exam, skills: curriculum.skills)
            }
        }
        let bank = Self(pools: pools)
        try bank.validateAvailability()
        return bank
    }

    public func questions(for profile: StudyProfile, count: Int) throws -> [EarnlyQuestion] {
        guard count > 0 else { throw PolicyError.invalidQuestionCount }
        let matching = practicePools(for: profile).flatMap(\.questions)
        let preferred = matching.filter { $0.difficulty == profile.preferredDifficulty }
        return Array((preferred + matching.filter { $0.difficulty != profile.preferredDifficulty }).prefix(count))
    }

    func practicePools(for profile: StudyProfile) -> [(exam: ExamType, questions: [EarnlyQuestion])] {
        let selected = profile.exams.filter { pools[$0] != nil }.sorted { $0.bankCode < $1.bankCode }
        // Keep legacy AP preferences and history intact while ensuring an existing
        // restricted user has a full practice set from which to earn access.
        let exams = selected.isEmpty ? [.sat] : selected
        return exams.compactMap { exam in pools[exam].map { (exam, $0) } }
    }

    private static func question(_ record: Record, in bank: Resource, exam: ExamType,
                                 skills: [String: CurriculumTag]) throws -> EarnlyQuestion {
        guard record.id.hasPrefix(exam.bankCode.replacingOccurrences(of: ":", with: "-") + "-"),
              record.id.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) != nil,
              let skill = skills[record.skill], !record.stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              record.options.count == 4, record.options.indices.contains(record.key),
              Set(record.options.map(cleanChoice)).count == 4, record.options.allSatisfy({ !cleanChoice($0).isEmpty }),
              record.explanation.trimmingCharacters(in: .whitespacesAndNewlines).count >= 12 else {
            throw ExamBankError.invalid("Invalid question: \(record.id)")
        }
        let isMath = skill.section == "Math" || skill.section == "Mathematics"
        if isMath {
            guard let calculation = record.calculation,
                  MathVerification.matches(calculation, answers: record.options, key: record.key, unit: record.unit) else {
                throw ExamBankError.invalid("Unverified math key or equivalent distractors: \(record.id)")
            }
        } else if record.calculation != nil || record.unit != nil || record.provenance == .deterministicTemplate {
            throw ExamBankError.invalid("Unexpected math verification metadata: \(record.id)")
        }
        let sources = (record.source.map { [$0] } ?? []) + (record.sources ?? [])
        guard sources.allSatisfy({ $0.scheme == "https" && $0.host != nil && $0.user == nil && $0.password == nil }),
              exam != .ap(subjectCode: APSubject.usHistory.rawValue) || !sources.isEmpty,
              record.java == nil || (exam == .ap(subjectCode: APSubject.computerScienceA.rawValue)
                  && record.passage != nil && ["output", "compileError"].contains(record.java?.mode ?? "")) else {
            throw ExamBankError.invalid("Invalid source or code passage metadata: \(record.id)")
        }
        var seenSources = Set<URL>()
        let uniqueSources = sources.filter { seenSources.insert($0).inserted }
        return EarnlyQuestion(
            id: record.id, exam: exam, topic: skill.skill, difficulty: record.difficulty, stem: record.stem,
            options: record.options.enumerated().map { .init(id: String($0.offset), text: $0.element) },
            correctAnswerID: String(record.key), explanation: record.explanation,
            passage: record.passage.flatMap { bank.passages[$0] },
            content: .init(version: bank.version, curriculum: skill, provenance: record.provenance ?? .original,
                           review: isMath ? .programmaticallyVerified : .editorialReview,
                           calculator: record.calculator, sources: uniqueSources.isEmpty ? nil : uniqueSources,
                           isCodePassage: record.java != nil ? true : nil),
            exhibit: record.exhibit.flatMap { bank.exhibits[$0] }
        )
    }

    private static func matches(_ tag: CurriculumTag, exam: ExamType) -> Bool {
        guard tag.isValid else { return false }
        switch exam {
        case .sat, .psat:
            return SATDomain(rawValue: tag.domain)?.section.rawValue == tag.section
        case .act:
            return actDomains[tag.section]?.contains(tag.domain) == true
        case .ap:
            return [tag.unit, tag.objective].allSatisfy { $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false }
        }
    }

    private func validateAvailability() throws {
        var exact = Set<String>()
        let items = questions
        guard items.allSatisfy({ $0.isValid && $0.curriculum?.isValid == true }),
              Set(items.map(\.id)).count == items.count else {
            throw ExamBankError.invalid("Duplicate identifier or invalid question")
        }
        for item in items {
            let fingerprint = Self.normalize([item.passage, item.exhibit?.title, item.stem].compactMap { $0 }.joined(separator: " "))
            guard exact.insert(fingerprint).inserted else {
                throw ExamBankError.invalid("Duplicate question: \(item.id)")
            }
        }
        let required = ScreenTimePolicy.standard.requiredQuestions
        for exam in Set(Self.supportedExams).union(pools.keys) {
            guard let items = pools[exam], items.count >= required,
                  Set(items.map(\.difficulty)) == Set(QuestionDifficulty.allCases) else {
                throw ExamBankError.invalid("Insufficient coverage for \(exam.title)")
            }
            let tags = items.compactMap(\.curriculum)
            let domains = Dictionary(grouping: tags, by: \.section).mapValues { Set($0.map(\.domain)) }
            switch exam {
            case .sat, .psat:
                let expected = Dictionary(grouping: SATDomain.allCases, by: { $0.section.rawValue })
                    .mapValues { Set($0.map(\.rawValue)) }
                guard domains == expected else { throw ExamBankError.invalid("Missing domain in \(exam.title)") }
            case .act:
                guard domains == Self.actDomains else { throw ExamBankError.invalid("Missing ACT reporting category") }
            case .ap:
                break
            }
        }
    }

    public func validationReport() throws -> Report {
        let items = questions.sorted { $0.id < $1.id }
        func shingles(_ text: String) -> Set<String> {
            let tokens = Self.normalize(text).split(separator: " ").map { token in
                token.allSatisfy(\.isNumber) ? "#" : String(token)
            }
            return Set(zip(zip(tokens, tokens.dropFirst()), tokens.dropFirst(2)).map {
                "\($0.0.0) \($0.0.1) \($0.1)"
            })
        }
        let stems = items.map { shingles($0.stem) }
        let fullText = items.map { shingles([$0.passage, $0.exhibit?.title, $0.stem].compactMap { $0 }.joined(separator: " ")) }
        var legacyTemplatePairs = 0
        for left in items.indices {
            for right in items.indices.prefix(left) {
                let first = items[left], second = items[right]
                let shareContext = first.passage == second.passage && first.exhibit == second.exhibit
                let a = shareContext ? stems[left] : fullText[left]
                let b = shareContext ? stems[right] : fullText[right]
                let smaller = min(a.count, b.count), larger = max(a.count, b.count)
                guard smaller >= 7, smaller * 100 >= larger * 82 else { continue }
                let overlap = a.intersection(b).count
                let union = a.count + b.count - overlap
                guard overlap * 100 >= union * 82 else { continue }
                if first.content == nil && second.content == nil && first.curriculum?.section == "Math"
                    && first.topic == second.topic {
                    legacyTemplatePairs += 1
                } else {
                    throw ExamBankError.invalid("Near-duplicate questions: \(first.id), \(second.id)")
                }
            }
        }

        func counts(_ name: (EarnlyQuestion) -> String) -> [String: Int] {
            Dictionary(grouping: items, by: name).mapValues(\.count)
        }
        return Report(
            schemaVersion: 1, total: items.count, countsByExam: counts { $0.exam.title },
            countsBySection: counts { "\($0.exam.title) / \($0.curriculum?.section ?? "")" },
            countsByDomain: counts { "\($0.exam.title) / \($0.curriculum?.section ?? "") / \($0.curriculum?.domain ?? "")" },
            countsBySkill: counts {
                "\($0.exam.title) / \($0.curriculum?.section ?? "") / \($0.curriculum?.domain ?? "") / \($0.topic)"
            },
            countsByDifficulty: counts { $0.difficulty.rawValue },
            countsByReview: counts { item in
                if let review = item.content?.review { return review.rawValue }
                return item.curriculum?.section == "Math" ? "programmaticallyVerified" : "editorialReview"
            },
            legacyTemplatePairs: legacyTemplatePairs, exactDuplicates: 0, unexpectedNearDuplicates: 0,
            sessionMinimum: ScreenTimePolicy.standard.requiredQuestions, rejectedItems: 0, educatorReviewed: 0
        )
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    private static func cleanChoice(_ text: String) -> String {
        text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
