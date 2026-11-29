import Foundation

public enum RewardError: Error, Equatable, Sendable {
    case ledgerCapacityExceeded
}

/// One credit per completed session. Activation and threshold evidence are separate.
/// A reached threshold establishes a lower bound on consumption, never exact use.
public struct RewardTransaction: Codable, Equatable, Identifiable, Sendable {
    public var id: PracticeSession.ID { sessionID }
    public let sessionID: PracticeSession.ID
    public let earnedMinutes: Int
    public let earnedAt: Date
    public internal(set) var activatedAt: Date?
    public internal(set) var thresholdReachedAt: Date?

    // Missing counters are legacy whole-credit records.
    var allocatedMinutes: Int?
    var consumedMinutes: Int?
    var unconfirmedAllocatedMinutes: Int?

    public var allocatedSeconds: Int { committedMinutes * 60 }
    public var earnedSeconds: Int { earnedMinutes * 60 }

    var committedMinutes: Int { allocatedMinutes ?? (activatedAt == nil ? 0 : earnedMinutes) }
    var confirmedAllocatedMinutes: Int { committedMinutes - (unconfirmedAllocatedMinutes ?? 0) }
    var verifiedMinutes: Int { consumedMinutes ?? (thresholdReachedAt == nil ? 0 : earnedMinutes) }

    public var consumedAtLeastMinutes: Int? {
        verifiedMinutes == 0 ? nil : verifiedMinutes
    }
}

/// Uses a single session key for retries, accounting and persisted uniqueness.
public struct RewardLedger: Codable, Equatable, Sendable {
    public internal(set) var transactions: [PracticeSession.ID: RewardTransaction] = [:]

    init() {}

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        transactions = try fields.decode([PracticeSession.ID: RewardTransaction].self, forKey: .transactions)
        guard hasValidTotal else {
            throw DecodingError.dataCorruptedError(forKey: .transactions, in: fields,
                                                  debugDescription: "Invalid earned minutes")
        }
    }

    public var totalEarnedMinutes: Int {
        // The store validates the sum on load and before adding a credit.
        transactions.values.reduce(0) { $0 + $1.earnedMinutes }
    }

    var hasValidTotal: Bool {
        var total = 0
        for transaction in transactions.values {
            let (sum, overflow) = total.addingReportingOverflow(transaction.earnedMinutes)
            guard transaction.earnedMinutes > 0, !overflow, sum <= Int.max / 60,
                  (0...transaction.earnedMinutes).contains(transaction.committedMinutes),
                  (0...transaction.committedMinutes).contains(transaction.unconfirmedAllocatedMinutes ?? 0),
                  (0...transaction.confirmedAllocatedMinutes).contains(transaction.verifiedMinutes),
                  (transaction.confirmedAllocatedMinutes > 0) == (transaction.activatedAt != nil),
                  (transaction.verifiedMinutes > 0) == (transaction.thresholdReachedAt != nil)
            else { return false }
            total = sum
        }
        return true
    }
}

struct RewardSlice: Codable, Equatable, Sendable {
    let sessionID: UUID
    let minutes: Int
}

extension RewardLedger {
    var totalAllocatedMinutes: Int { transactions.values.reduce(0) { $0 + $1.committedMinutes } }
    var totalVerifiedMinutes: Int { transactions.values.reduce(0) { $0 + $1.verifiedMinutes } }

    var newestFirst: [RewardTransaction] {
        transactions.values.sorted {
            if $0.earnedAt == $1.earnedAt { return $0.id.uuidString > $1.id.uuidString }
            return $0.earnedAt > $1.earnedAt
        }
    }

    func reserve(upTo limit: Int) -> UsageCycle? {
        var remaining = limit
        var slices: [RewardSlice] = []
        for credit in newestFirst.reversed() where credit.committedMinutes < credit.earnedMinutes {
            let amount = min(remaining, credit.earnedMinutes - credit.committedMinutes)
            slices.append(.init(sessionID: credit.sessionID, minutes: amount))
            remaining -= amount
            if remaining == 0 { break }
        }
        guard let first = slices.first else { return nil }
        return UsageCycle(id: UUID(), thresholdMinutes: limit - remaining,
                          rewardSessionID: first.sessionID, rewardSlices: slices)
    }

    mutating func allocate(_ cycle: UsageCycle, at date: Date, confirmed: Bool = true) throws {
        for slice in cycle.slices {
            guard var credit = transactions[slice.sessionID],
                  slice.minutes <= credit.earnedMinutes - credit.committedMinutes else {
                throw LifecycleError.missingCredit
            }
            credit.allocatedMinutes = credit.committedMinutes + slice.minutes
            if confirmed {
                credit.activatedAt = credit.activatedAt ?? max(credit.earnedAt, date)
            } else {
                credit.unconfirmedAllocatedMinutes = (credit.unconfirmedAllocatedMinutes ?? 0) + slice.minutes
            }
            transactions[slice.sessionID] = credit
        }
    }

    mutating func recordThreshold(_ cycle: UsageCycle, at date: Date) throws {
        for slice in cycle.slices {
            guard var credit = transactions[slice.sessionID], let activatedAt = credit.activatedAt,
                  slice.minutes <= credit.confirmedAllocatedMinutes - credit.verifiedMinutes else {
                throw LifecycleError.missingCredit
            }
            credit.consumedMinutes = credit.verifiedMinutes + slice.minutes
            credit.thresholdReachedAt = max(credit.thresholdReachedAt ?? activatedAt, date)
            transactions[slice.sessionID] = credit
        }
    }
}
