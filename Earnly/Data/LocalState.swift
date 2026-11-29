import Foundation

struct LocalState: Codable, Equatable, Sendable {
    static let currentVersion = 2
    private(set) var version: Int = Self.currentVersion
    var profile = StudyProfile()
    var policy = ScreenTimePolicy.standard
    var selection: ActivitySelection?
    var lifecycle = Lifecycle()
    var sessions: [UUID: PracticeSession] = [:]
    var ledger = RewardLedger()
    var practiceSessionID: UUID?
    var satConsentID: UUID?
    var satCandidates: [SATMathCandidate]?

    var incompleteSession: PracticeSession? {
        let id = practiceSessionID ?? lifecycle.stage.activeSessionID
        guard let id, let session = sessions[id], !session.isComplete else { return nil }
        return session
    }

    var reservation: UsageCycle? {
        switch lifecycle.stage {
        case let .installing(cycle), let .releasing(cycle): cycle.rewardSessionID == nil ? nil : cycle
        default: nil
        }
    }

    var bankedMinutes: Int {
        ledger.totalEarnedMinutes - ledger.totalAllocatedMinutes - (reservation?.thresholdMinutes ?? 0)
    }

    mutating func migrate() {
        guard version == 1 else { return }
        if let id = lifecycle.stage.activeSessionID, let session = sessions[id] {
            if !session.isComplete {
                practiceSessionID = id
            }
        }
        let pendingID: UUID?
        switch lifecycle.stage {
        case let .pending(_, id), let .pausedReward(id): pendingID = id
        default: pendingID = nil
        }
        if let id = pendingID, let session = sessions[id], let earnedAt = session.completedAt,
           ledger.transactions[id] == nil {
            ledger.transactions[id] = .init(sessionID: id, earnedMinutes: session.rewardMinutes, earnedAt: earnedAt)
        }
        version = Self.currentVersion
    }

    enum CodingKeys: String, CodingKey {
        case version, profile, policy, selection, lifecycle, sessions, ledger, practiceSessionID, satConsentID, satCandidates
    }

    var isValid: Bool {
        guard selection?.isValid != false,
              sessions.allSatisfy({ $0.key == $0.value.id && $0.value.isValid }),
              ledger.transactions.allSatisfy({ key, credit in
                  guard key == credit.sessionID, let session = sessions[key],
                        let completedAt = session.completedAt,
                        credit.earnedMinutes == session.rewardMinutes, credit.earnedAt >= completedAt else {
                      return false
                  }
                  if let activated = credit.activatedAt, activated < credit.earnedAt { return false }
                  if let reached = credit.thresholdReachedAt {
                      guard let activated = credit.activatedAt, reached >= activated else { return false }
                  }
                  return true
              }) else { return false }

        guard ledger.hasValidTotal,
              practiceSessionID.map({ sessions[$0]?.isComplete == false }) != false else { return false }
        if let reservation {
            guard validCycle(reservation), bankedMinutes >= 0 else { return false }
            guard reservation.slices.allSatisfy({ slice in
                guard let credit = ledger.transactions[slice.sessionID] else { return false }
                return slice.minutes <= credit.earnedMinutes - credit.committedMinutes
            }) else { return false }
        }

        if let cycle = lifecycle.stage.cycle {
            guard selection != nil, policy.isEnabled, validCycle(cycle) else { return false }
        } else {
            guard selection == nil, lifecycle.failure == nil, !lifecycle.needsSelectionRefresh else { return false }
        }
        if let last = lifecycle.lastThreshold {
            guard validCycle(last), thresholdRecorded(last) else { return false }
        }

        if lifecycle.needsShieldReconciliation {
            switch lifecycle.stage {
            case .installing, .restricted, .practicing, .pending: break
            default: return false
            }
        }
        if let failure = lifecycle.failure {
            switch (lifecycle.stage, failure) {
            case (.available, .monitoringInterrupted), (.installing, .monitoringInterrupted),
                 (.releasing, .monitoringInterrupted), (.installing, .monitoring), (.installing, .thresholdBeforeRelease),
                 (.releasing, .thresholdBeforeRelease), (.releasing, .shield), (.shielding, .shield): break
            case (.installing, .shield), (.restricted, .shield), (.practicing, .shield), (.pending, .shield):
                guard lifecycle.needsShieldReconciliation else { return false }
            default: return false
            }
        }

        if let closure = lifecycle.unverifiedClosure {
            guard lifecycle.stage.cycle?.id == closure else { return false }
            switch lifecycle.stage {
            case .restricted, .practicing, .pending: break
            default: return false
            }
        }

        switch lifecycle.stage {
        case .unconfigured:
            return true
        case let .pausedReward(sessionID):
            return !policy.isEnabled && sessions[sessionID]?.isComplete == true
                && ledger.transactions[sessionID]?.committedMinutes == 0
        case .installing, .releasing:
            return true
        case let .available(cycle):
            return cycle.slices.allSatisfy { (ledger.transactions[$0.sessionID]?.committedMinutes ?? 0) >= $0.minutes }
        case let .shielding(cycle):
            return thresholdRecorded(cycle)
        case let .restricted(cycle):
            return canPractice(after: cycle)
        case let .practicing(cycle, sessionID):
            return canPractice(after: cycle) && sessions[sessionID]?.isComplete == false
        case let .pending(cycle, sessionID):
            return canPractice(after: cycle) && ledger.transactions[sessionID] != nil
        }
    }

    private func validCycle(_ cycle: UsageCycle) -> Bool {
        guard (1...(Int.max / 60)).contains(cycle.thresholdMinutes) else { return false }
        guard let first = cycle.rewardSessionID else {
            return cycle.slices.isEmpty && InitialAllowance(rawValue: cycle.thresholdMinutes) != nil
        }
        let slices = cycle.slices
        guard slices.first?.sessionID == first,
              Set(slices.map(\.sessionID)).count == slices.count else { return false }
        var remaining = cycle.thresholdMinutes
        for slice in slices {
            guard slice.minutes > 0, slice.minutes <= remaining,
                  (ledger.transactions[slice.sessionID]?.earnedMinutes ?? 0) >= slice.minutes else { return false }
            remaining -= slice.minutes
        }
        return remaining == 0
    }

    private func canPractice(after cycle: UsageCycle) -> Bool {
        let debited = cycle.slices.allSatisfy {
            (ledger.transactions[$0.sessionID]?.committedMinutes ?? 0) >= $0.minutes
        }
        return thresholdRecorded(cycle) || (lifecycle.unverifiedClosure == cycle.id && debited)
    }

    private func thresholdRecorded(_ cycle: UsageCycle) -> Bool {
        cycle.slices.allSatisfy { (ledger.transactions[$0.sessionID]?.verifiedMinutes ?? 0) >= $0.minutes }
    }
}
