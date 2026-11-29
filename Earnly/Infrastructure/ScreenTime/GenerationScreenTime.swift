import Foundation
import OSLog

/// DeviceActivity operations run outside the file lock because callbacks can start during registration.
/// Shield writes run under the generation lock so a stale callback cannot race a release.
protocol ScreenTimeBackend: Sendable {
    func install(_ registration: MonitoringRegistration, selection: StoredActivitySelection) throws
    func contains(_ registration: MonitoringRegistration, selection: StoredActivitySelection) throws -> Bool
    func stopOthers(keeping name: String?) throws
    func ensureCheckpoint() throws
    func stopCheckpoint() throws
    func apply(_ selection: StoredActivitySelection, excludingHost: HostShieldExclusion?) throws
    func clear() throws
    func shieldStatus() -> ShieldStatus
}

struct GenerationScreenTime: Sendable {
    let journal: ScreenTimeJournal
    let backend: any ScreenTimeBackend
    let now: @Sendable () -> Date
    var windowDuration: TimeInterval = 24 * 60 * 60

    private static let logger = Logger(subsystem: "EarnlySystems", category: "MonitoringRecovery")

    static let checkpointActivity = "earnly.restriction-checkpoint"

    func ensureCheckpoint() {
        do {
            let record = try journal.read()
            guard !record.retiring, record.registration != nil else { return }
            try backend.ensureCheckpoint()
        } catch {
            Self.logger.error("Could not register recurring restriction checkpoint")
        }
    }

    /// The recurring schedule has no usage event. It can repair a missed shield or
    /// close an exposed, unusable window while the host process is absent.
    func checkpoint(activity: String) throws {
        guard activity == Self.checkpointActivity else { return }
        Self.logger.debug("Received recurring restriction checkpoint")
        let record = try journal.read()
        guard !record.retiring, let registration = record.registration, let selection = record.selection else { return }
        if registration.threshold != nil {
            try reconcileThresholdShield(cycleID: registration.cycleID)
        } else if registration.expired || now() >= registration.end {
            try expire(activity: registration.name)
        } else if registration.releaseConfirmed, try !backend.contains(registration, selection: selection) {
            try expire(activity: registration.name)
        }
    }

    func prepareSelection(_ selection: StoredActivitySelection) throws {
        try journal.update { record in
            guard !record.retiring, record.registration == nil else { throw LifecycleError.configurationLocked }
            record.selection = selection
        }
    }

    /// Leave the current generation and scope in charge while verifying a replacement.
    /// Promotion changes the callback fence and persists an intent the host can replay.
    func replaceSelection(_ selection: StoredActivitySelection, policy: ScreenTimePolicy, replacing cycleID: UUID) throws {
        let candidate = makeRegistration(id: UUID(), selection: selection.summary, minutes: policy.initialAllowance.rawValue)
        try journal.update { record in
            guard !record.retiring, record.handoff == nil, record.replacement == nil,
                  record.registration == nil || record.registration?.cycleID == cycleID,
                  record.registration?.threshold == nil || record.registration?.thresholdAcknowledged == true else {
                throw LifecycleError.configurationLocked
            }
            record.replacement = SelectionReplacement(selection: selection, registration: candidate)
        }
        do {
            try backend.install(candidate, selection: selection)
            guard try backend.contains(candidate, selection: selection) else { throw ScreenTimeServiceError.monitoringFailed }
            try journal.update { record in
                guard !record.retiring, record.replacement?.registration == candidate,
                      record.registration?.threshold == nil || record.registration?.thresholdAcknowledged == true else {
                    throw LifecycleError.configurationLocked
                }
                record.selection = selection
                record.registration = candidate
                record.handoff = policy
                record.replacement = nil
            }
        } catch {
            try? cancelReplacement()
            throw error
        }
    }

    func cancelReplacement() throws {
        let record = try journal.read()
        guard let replacement = record.replacement else { return }
        try backend.stopOthers(keeping: record.registration?.name)
        try journal.update { record in
            guard record.replacement?.registration.cycleID == replacement.registration.cycleID else { return }
            record.replacement = nil
        }
    }

    func completeReplacement(cycleID: UUID) throws {
        try journal.update { record in
            guard record.registration?.cycleID == cycleID else { throw ScreenTimeServiceError.unknownCycle }
            record.handoff = nil
        }
    }

    private func makeRegistration(id: UUID, selection: ActivitySelection, minutes: Int) -> MonitoringRegistration {
        let start = now().addingTimeInterval(-120).roundedDownToSecond
        return MonitoringRegistration(cycleID: id, selectionID: selection.id, minutes: minutes,
                                      start: start, end: start.addingTimeInterval(windowDuration),
                                      timeZoneID: TimeZone.gmt.identifier)
    }

    func install(cycle: UsageCycle, selection: ActivitySelection) throws {
        let (registration, stored) = try journal.update { record in
            guard !record.retiring, let stored = record.selection, stored.summary == selection else {
                throw ScreenTimeServiceError.selectionNotFound
            }
            if let current = record.registration, current.cycleID == cycle.id {
                return (current, stored)
            }

            let registration = makeRegistration(id: cycle.id, selection: selection, minutes: cycle.thresholdMinutes)
            record.registration = registration
            return (registration, stored)
        }
        guard !registration.expired, now() < registration.end else { throw ScreenTimeServiceError.monitoringInterrupted }
        try backend.stopOthers(keeping: registration.name)
        if try !backend.contains(registration, selection: stored) {
            // If release might already have happened, reinstalling would reset an allowance in use.
            guard !registration.releaseRequested else { throw ScreenTimeServiceError.monitoringInterrupted }
            try backend.install(registration, selection: stored)
        }
        guard try backend.contains(registration, selection: stored) else {
            throw ScreenTimeServiceError.monitoringFailed
        }
    }

    func release(cycleID: UUID) throws {
        let snapshot = try journal.read()
        guard let registration = snapshot.registration, registration.cycleID == cycleID,
              let selection = snapshot.selection, !snapshot.retiring else { throw ScreenTimeServiceError.unknownCycle }
        // An already opened generation may have reached its threshold while the host was down.
        if registration.threshold != nil {
            if registration.releaseConfirmed { return }
            if registration.releaseRequested { throw ScreenTimeServiceError.monitoringInterrupted }
            throw ScreenTimeServiceError.earlyThreshold
        }
        guard !registration.expired, now() < registration.end,
              try backend.contains(registration, selection: selection) else {
            throw ScreenTimeServiceError.monitoringInterrupted
        }
        if registration.releaseConfirmed { return }

        // Journal the intent before touching the store. A threshold in this gap will
        // interrupt release, preserving the credit while preventing an automatic reset.
        try journal.update { record in
            guard !record.retiring, var active = record.registration, active.cycleID == cycleID else {
                throw ScreenTimeServiceError.unknownCycle
            }
            if active.threshold != nil {
                if active.releaseConfirmed { return }
                if active.releaseRequested { throw ScreenTimeServiceError.monitoringInterrupted }
                throw ScreenTimeServiceError.earlyThreshold
            }
            guard !active.expired, now() < active.end else { throw ScreenTimeServiceError.monitoringInterrupted }
            active.releaseRequested = true
            record.registration = active
        }

        try journal.update { record in
            guard !record.retiring, var active = record.registration, active.cycleID == cycleID else {
                throw ScreenTimeServiceError.unknownCycle
            }
            if active.threshold != nil {
                guard active.releaseConfirmed else { throw ScreenTimeServiceError.monitoringInterrupted }
                return
            }
            guard !active.expired, now() < active.end else { throw ScreenTimeServiceError.monitoringInterrupted }
            try backend.clear()
            active.releaseConfirmed = true
            record.registration = active
        }

        // Verify the same OS event after clearing the shield, before the host activates
        // the credit. A receipted threshold is also valid evidence if it arrived meanwhile.
        if (try? backend.contains(registration, selection: selection)) != true {
            let current = try? journal.read().registration
            guard current?.cycleID == cycleID, current?.threshold != nil else {
                throw ScreenTimeServiceError.monitoringInterrupted
            }
        }
    }

    func apply(selection: ActivitySelection, cycleID: UUID) throws {
        try journal.update { record in
            guard !record.retiring, let stored = record.selection, stored.summary == selection else {
                throw ScreenTimeServiceError.selectionNotFound
            }
            // A renewed selection can need a shield before a registration is prepared.
            if let active = record.registration, active.cycleID != cycleID {
                throw ScreenTimeServiceError.unknownCycle
            }
            try backend.apply(stored, excludingHost: record.hostShieldExclusion)
        }
    }

    func claimWarning(activity: String, event: String) throws -> Int? {
        try journal.update { record in
            guard !record.retiring, var active = record.registration,
                  active.name == activity, active.eventName == event, active.releaseConfirmed,
                  active.threshold == nil, !active.expired, now() < active.end,
                  active.warningIssued != true else { return nil }
            active.warningIssued = true
            record.registration = active
            return active.warningLeadSeconds
        }
    }

    @discardableResult
    func threshold(activity: String, event: String, reachedAt: Date) throws -> Bool {
        let cycleID = try journal.update { record -> UUID? in
            if !record.retiring, var replacement = record.replacement,
               replacement.registration.name == activity, replacement.registration.eventName == event {
                replacement.registration.threshold = UsageThresholdEvent(cycleID: replacement.registration.cycleID,
                                                                            reachedAt: reachedAt)
                record.replacement = replacement
                return nil
            }
            guard !record.retiring, var active = record.registration, !active.expired,
                  active.name == activity, active.eventName == event else { return nil }
            if active.threshold == nil {
                active.threshold = UsageThresholdEvent(cycleID: active.cycleID, reachedAt: reachedAt)
                record.registration = active
            }
            return active.cycleID
        }
        // Keep the receipt if the process dies or applying the store fails.
        guard let cycleID else {
            Self.logger.debug("Threshold callback did not match an active generation")
            return false
        }
        try reconcileThresholdShield(cycleID: cycleID)
        return true
    }

    func reconcileThresholdShield(cycleID: UUID) throws {
        try journal.update { record in
            guard !record.retiring, let active = record.registration, active.cycleID == cycleID,
                  active.threshold != nil, let selection = record.selection else { return }
            try backend.apply(selection, excludingHost: record.hostShieldExclusion)
        }
    }

    /// Fence late threshold callbacks before restoring the shield. If a threshold
    /// won the race, the host can instead process its actual usage receipt.
    @discardableResult
    func expire(activity: String) throws -> Bool {
        let result = try journal.update { record -> (UUID, Bool)? in
            guard !record.retiring, var active = record.registration, active.name == activity else {
                Self.logger.debug("Interval callback did not match an active generation")
                return nil
            }
            guard active.threshold == nil else { return nil }
            let newlyExpired = !active.expired
            active.expired = true
            record.registration = active
            return (active.cycleID, newlyExpired)
        }
        guard let (cycleID, newlyExpired) = result else { return false }
        if newlyExpired { Self.logger.notice("Marked allowance registration expired or missing") }
        try reconcileExpiredShield(cycleID: cycleID)
        return true
    }

    func reconcileExpiredShield(cycleID: UUID) throws {
        try journal.update { record in
            guard !record.retiring, let active = record.registration, active.cycleID == cycleID,
                  active.expired, let selection = record.selection else { return }
            try backend.apply(selection, excludingHost: record.hostShieldExclusion)
        }
    }

    func acknowledge(cycleID: UUID) throws {
        try journal.update { record in
            guard var active = record.registration, active.cycleID == cycleID, active.threshold != nil else { return }
            active.thresholdAcknowledged = true
            record.registration = active
        }
    }

    /// Fence callbacks before stopping registrations. Retain the marker until both effects succeed.
    func retire(clearSelection: Bool, leaveFence: Bool = false, authorizationLost: Bool = false) throws {
        do {
            try journal.update { record in
                record.retiring = true
                record.authorizationRetirement = authorizationLost
            }
        } catch let error as ScreenTimePersistenceError {
            // A corrupt or unknown record is already unreadable to callbacks. Clear our store
            // even so, preserving the original bytes and keeping reconfiguration blocked.
            switch error {
            case .corrupt, .unsupportedVersion:
                try stopAndClear()
                return
            default: throw error
            }
        }
        try stopAndClear()
        if !leaveFence { try finishRetirement(clearSelection: clearSelection) }
    }

    func finishRetirement(clearSelection: Bool) throws {
        try journal.update { record in
            record.registration = nil
            record.replacement = nil
            record.handoff = nil
            if clearSelection { record.selection = nil }
            record.retiring = false
            record.authorizationRetirement = nil
        }
    }

    private func stopAndClear() throws {
        do {
            try backend.stopCheckpoint()
            try backend.stopOthers(keeping: nil)
        } catch {
            // Try clearing even if stopping failed. A durable retirement marker fences callbacks.
            try journal.exclusive { try backend.clear() }
            throw error
        }
        try journal.exclusive { try backend.clear() }
    }
}

private extension Date {
    var roundedDownToSecond: Date {
        Date(timeIntervalSince1970: timeIntervalSince1970.rounded(.down))
    }
}
