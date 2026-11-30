import Foundation

public struct CurriculumTag: Codable, Equatable, Sendable {
    public let section: String
    public let domain: String
    public let skill: String
    public var unit: String? = nil
    public var objective: String? = nil

    var isValid: Bool {
        [section, domain, skill].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

public struct QuestionContent: Codable, Equatable, Sendable {
    public enum Calculator: String, Codable, Sendable {
        case required, permitted, notPermitted

        public var title: String {
            switch self {
            case .required: "Calculator required"
            case .permitted: "Calculator permitted"
            case .notPermitted: "Calculator-free practice"
            }
        }
    }

    public enum Review: String, Codable, Sendable {
        case programmaticallyVerified, editorialReview
    }

    public enum Provenance: String, Codable, Sendable {
        case original, deterministicTemplate
    }

    public let version: Int
    public let curriculum: CurriculumTag
    public let provenance: Provenance
    public let review: Review
    public var calculator: Calculator? = nil
    public var sources: [URL]? = nil
    public var isCodePassage: Bool? = nil
}

/// Snapshotted with assigned questions, including data used to interpret a chart.
public struct QuestionExhibit: Codable, Equatable, Sendable {
    public enum Format: String, Codable, Sendable { case table, barChart }
    public let title: String
    public let format: Format
    public let columns: [String]
    public let rows: [[String]]

    var isValid: Bool {
        guard !title.isEmpty, (2...6).contains(columns.count), !rows.isEmpty,
              columns.allSatisfy({ !$0.isEmpty }), Set(columns).count == columns.count,
              rows.allSatisfy({ $0.count == columns.count && $0.allSatisfy { !$0.isEmpty } }) else { return false }
        if format == .barChart {
            return columns.count == 2 && Set(rows.map { $0[0] }).count == rows.count
                && rows.allSatisfy { Double($0[1]).map { $0.isFinite && $0 >= 0 } == true }
        }
        return true
    }
}
