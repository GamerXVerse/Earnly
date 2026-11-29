import Foundation

/// One honest sentence about whether monitoring is running, derived only from the snapshot.
struct MonitoringStatus: Equatable {
    enum Kind: Equatable { case on, pending, off, failed }
    let kind: Kind
    let text: String

    static func make(from snapshot: ServiceSnapshot?) -> MonitoringStatus {
        guard let s = snapshot else { return .init(kind: .pending, text: "Checking monitoring status") }
        if s.stage == .failed(.cleanupPending) {
            return .init(kind: .failed, text: "Finishing Screen Time cleanup")
        }
        if !s.policy.isEnabled { return .init(kind: .off, text: "Monitoring is off") }
        guard s.authorization == .approved else {
            let text = s.authorization == .unavailable ? "Screen Time access could not be verified" : "Screen Time access required"
            return .init(kind: .off, text: text)
        }
        if s.stage == .selectionRequired {
            return .init(kind: .off, text: "Choose your apps again to resume monitoring")
        }
        guard let selection = s.selection, !selection.isEmpty else {
            return .init(kind: .off, text: "Not monitoring. No apps are chosen.")
        }
        switch s.stage {
        case .unconfigured, .selectionRequired, .authorizationUnavailable:
            return .init(kind: .off, text: "Not monitoring. Choose your apps again.")
        case .configuring: return .init(kind: .pending, text: "Setting up monitoring")
        case .applyingShield: return .init(kind: .pending, text: "Applying restriction")
        case .failed(.monitoringInterrupted): return .init(kind: .failed, text: "Monitoring was interrupted")
        case .failed(.shield): return .init(kind: .failed, text: "Couldn't update restrictions")
        case .failed: return .init(kind: .failed, text: "Monitoring failed to start")
        case .available:
            if let rewardMinutes = s.releasedRewardMinutes {
                return .init(kind: .on, text: "Monitoring your \(rewardMinutes)-minute reward allowance")
            }
            return .init(kind: .on, text: "Monitoring is on")
        case .restricted, .practiceInProgress:
            return .init(kind: .on, text: "Monitoring is on. Your selected apps are restricted.")
        case .rewardPending:
            return .init(kind: .pending, text: "Preparing the next allowance")
        }
    }
}

extension AppModel {
    var monitoringStatus: MonitoringStatus {
        let status = MonitoringStatus.make(from: snapshot)
        if (reconciliationsInProgress > 0 || isRetrying), snapshot?.policy.isEnabled == true,
           snapshot?.authorization == .approved, status.kind == .failed {
            return .init(kind: .pending, text: "Restoring monitoring")
        }
        return status
    }
}
