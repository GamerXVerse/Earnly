import Foundation
import OSLog

public enum NativeMonitoringStatus: Equatable, Sendable {
    case unconfigured
    case pending
    case registered(UsageCycle)
    case shielded
    case interrupted
    case cleanupPending
    case unavailable
}

public struct NativeDashboard: Equatable, Sendable {
    public let dashboard: DashboardSnapshot
    public let monitoring: NativeMonitoringStatus
    /// A credited reward is at the release step, including when the latest release failed.
    public let rewardReleasePending: Bool
}

/// The coordinator is the only host writer for platform operations. The App Group lock
/// coordinates those operations with the Device Activity Monitor process.
actor ScreenTimeCoordinator {
    private let system: EarnlySystem
    private let authorization: any ScreenTimeAuthorizing
    private let platform: GenerationScreenTime
    private var commandInProgress = false
    private var attemptedLaunchAuthorizationRefresh = false
    private static let logger = Logger(subsystem: "EarnlySystems", category: "MonitoringRecovery")

    init(system: EarnlySystem, authorization: any ScreenTimeAuthorizing, platform: GenerationScreenTime) {
        self.system = system
        self.authorization = authorization
        self.platform = platform
    }

    func dashboard() async -> NativeDashboard {
        var dashboard = await system.dashboard()
        let monitoring: NativeMonitoringStatus
        if let record = try? platform.journal.read() {
            if record.retiring {
                monitoring = .cleanupPending
            } else if !dashboard.policy.isEnabled {
                monitoring = .unconfigured
            } else if dashboard.authorization != .approved {
                monitoring = .unavailable
            } else {
                switch dashboard.restriction {
                case let .available(cycle):
                    if let active = record.registration, active.cycleID == cycle.id, active.releaseConfirmed,
                       active.threshold != nil, platform.backend.shieldStatus() == .applied {
                        monitoring = .shielded
                        dashboard.activeAllowanceSeconds = nil
                        dashboard.restrictionStatus = dashboard.bankedSeconds > 0 ? .activatingEarnedTime : .restricted
                    } else if let active = record.registration, active.cycleID == cycle.id, let selection = record.selection,
                       active.threshold == nil, !active.expired, platform.now() < active.end,
                       active.releaseConfirmed,
                       (try? platform.backend.contains(active, selection: selection)) == true,
                       platform.backend.shieldStatus() == .clear {
                        monitoring = .registered(cycle)
                    } else {
                        monitoring = .interrupted
                    }
                case .restricted, .practiceInProgress:
                    monitoring = platform.backend.shieldStatus() == .applied ? .shielded : .interrupted
                case .configuring, .applyingShield, .rewardPending: monitoring = .pending
                case .failed: monitoring = .interrupted
                case .unconfigured, .selectionRequired: monitoring = .unconfigured
                case .authorizationUnavailable: monitoring = .unavailable
                }
            }
        } else {
            monitoring = .unavailable
        }
        if monitoring == .cleanupPending || monitoring == .interrupted || monitoring == .unavailable {
            dashboard.activeAllowanceSeconds = nil
            switch dashboard.restrictionStatus {
            case .paused, .authorizationRequired: break
            default: dashboard.restrictionStatus = .unavailable
            }
        }
        let rewardReleasePending: Bool
        if let cycle = await system.currentCycle(), cycle.rewardSessionID != nil {
            rewardReleasePending = await system.isAwaitingAccessRelease(cycleID: cycle.id)
        } else {
            rewardReleasePending = false
        }
        return NativeDashboard(dashboard: dashboard, monitoring: monitoring, rewardReleasePending: rewardReleasePending)
    }

    func requestAuthorization() async throws -> AuthorizationState {
        try beginCommand()
        defer { commandInProgress = false }
        do {
            if await authorization.authorizationState() != .approved {
                _ = try await authorization.requestAuthorization()
            }
        } catch {
            try await reconcileAuthorization()
            throw error
        }
        try await reconcileAuthorization()
        try await resumePendingWork()
        return await system.dashboard().authorization
    }

    func activate() async throws {
        try beginCommand()
        defer { commandInProgress = false }
        var status = await authorization.authorizationState()
        if status == .notDetermined, !attemptedLaunchAuthorizationRefresh,
           await system.isAwaitingAuthorizationRefresh(),
           await system.currentCycle() != nil,
           (try? platform.journal.read().retiring) == false {
            attemptedLaunchAuthorizationRefresh = true
            do {
                status = try await authorization.requestAuthorization()
            } catch {
                // A failed refresh can still publish a definitive denial. An unresolved
                // result leaves the existing generation and its threshold receipt intact.
                status = await authorization.authorizationState()
            }
        }
        do {
            try await reconcileAuthorization(status: status)
            try await resumePendingWork()
        } catch {
            Self.logger.error("Automatic Screen Time reconciliation failed")
            throw error
        }
    }

    private func resumePendingWork() async throws {
        if let record = try? platform.journal.read(), record.retiring {
            let needsSelectionRefresh = await system.needsSelectionRefresh()
            if record.authorizationRetirement == true
                || (record.authorizationRetirement == nil && needsSelectionRefresh) {
                try await retireForAuthorizationLoss()
            } else {
                try await disableWhileHoldingCommand()
            }
            return
        }
        let current = await system.dashboard()
        guard current.authorization == .approved, current.policy.isEnabled else { return }
        try await recoverReplacement()
        let dashboard = await system.dashboard()
        if dashboard.restriction == .failed(.monitoring) || dashboard.restriction == .failed(.shield) {
            try await system.retryPendingOperation()
        }
        try await drive()
        if dashboard.selection != nil { platform.ensureCheckpoint() }
    }

    func saveStudyProfile(_ profile: StudyProfile) async throws {
        try beginCommand()
        defer { commandInProgress = false }
        try await system.saveStudyProfile(profile)
    }

    func setUnconfiguredAllowance(_ allowance: InitialAllowance) async throws {
        try beginCommand()
        defer { commandInProgress = false }
        try await system.setUnconfiguredAllowance(allowance)
    }

    func configure(policy: ScreenTimePolicy, selection: StoredActivitySelection) async throws {
        try beginCommand()
        defer { commandInProgress = false }
        guard policy.isEnabled else { throw LifecycleError.disabledPolicy }
        try await reconcileAuthorization()
        try await recoverReplacement()
        let dashboard = await system.dashboard()
        guard dashboard.authorization == .approved else {
            throw LifecycleError.authorizationRequired(dashboard.authorization)
        }

        try await system.validatePractice(policy: policy)
        if dashboard.restriction == .selectionRequired {
            try await retireForAuthorizationLoss()
            try platform.prepareSelection(selection)
            try await system.replaceRevokedSelection(selection.summary)
        } else if let cycle = await system.currentCycle() {
            if try platform.journal.read().retiring { throw LifecycleError.configurationLocked }
            try await system.checkConfigurationReset()
            try platform.replaceSelection(selection, policy: policy, replacing: cycle.id)
            try await recoverReplacement()
        } else {
            if try platform.journal.read().retiring { try await disableWhileHoldingCommand() }
            try platform.prepareSelection(selection)
            try await system.configure(policy: policy, selection: selection.summary)
        }
        Self.logger.notice("Enabled monitoring configuration")
        try await drive()
        platform.ensureCheckpoint()
    }

    private func recoverReplacement() async throws {
        let record = try platform.journal.read()
        if record.retiring { return }
        if record.replacement != nil {
            try platform.cancelReplacement()
        }
        if let handoff = record.handoff, let selection = record.selection, let registration = record.registration {
            try await system.adoptReplacement(policy: handoff, selection: selection.summary,
                                              cycleID: registration.cycleID)
            try platform.completeReplacement(cycleID: registration.cycleID)
        }
    }

    func finishPractice(sessionID: UUID) async throws -> RewardTransaction {
        try beginCommand()
        defer { commandInProgress = false }
        // The private state verifies completion and commits the sole credit before any effect.
        _ = try await system.grantReward(for: sessionID)
        try await reconcileAuthorization()
        if await system.dashboard().authorization == .approved,
           !(try platform.journal.read().retiring) {
            try await recoverReplacement()
            try await drive()
        }
        return try await system.grantReward(for: sessionID)
    }

    func retry() async throws {
        try beginCommand()
        defer { commandInProgress = false }
        try await reconcileAuthorization()
        if await system.dashboard().restriction == .failed(.thresholdBeforeRelease) {
            try await system.retryPendingOperation()
        }
        try await resumePendingWork()
    }

    func disable() async throws {
        try beginCommand()
        defer { commandInProgress = false }
        try await disableWhileHoldingCommand()
    }

    #if DEBUG
    func resetDevelopmentData() async throws {
        try beginCommand()
        defer { commandInProgress = false }
        // Fence extension callbacks and stop Earnly's restrictions before deleting learning data.
        try platform.retire(clearSelection: true, leaveFence: true)
        try await system.resetDevelopmentData()
        try platform.journal.resetDevelopmentData()
        attemptedLaunchAuthorizationRefresh = false
    }
    #endif

    private func disableWhileHoldingCommand() async throws {
        Self.logger.notice("Retiring monitoring configuration")
        try platform.retire(clearSelection: true, leaveFence: true)
        let receipt = try? platform.journal.read().registration
        try await system.pauseScreenTime(retiring: receipt)
        try platform.finishRetirement(clearSelection: true)
    }

    private func beginCommand() throws {
        guard !commandInProgress else { throw ScreenTimeServiceError.operationInProgress }
        commandInProgress = true
    }

    private func reconcileAuthorization() async throws {
        try await reconcileAuthorization(status: authorization.authorizationState())
    }

    private func reconcileAuthorization(status: AuthorizationState) async throws {
        let previous = await system.dashboard().authorization
        try await system.handle(.authorizationChanged(status))
        let reconciled = await system.dashboard().authorization
        if reconciled != previous {
            Self.logger.notice("Screen Time authorization changed to \(reconciled.rawValue, privacy: .public)")
        }
        if reconciled == .revoked || reconciled == .denied {
            let record = try? platform.journal.read()
            if record == nil || record?.registration != nil || record?.selection != nil || record?.retiring == true {
                if record?.retiring == true, record?.authorizationRetirement == false {
                    try await disableWhileHoldingCommand()
                } else {
                    try await retireForAuthorizationLoss()
                }
            }
        }
    }

    private func retireForAuthorizationLoss() async throws {
        try platform.retire(clearSelection: true, leaveFence: true, authorizationLost: true)
        try await system.reconcileRetiredRegistration(try? platform.journal.read().registration)
        try platform.finishRetirement(clearSelection: true)
    }

    private func drive() async throws {
        // A receipt can lead to a shield, one reservation, registration and release.
        for _ in 0..<6 {
            try await reconcileRegistration()
            try await system.reserveBankIfRestricted()
            guard let operation = await system.pendingOperation() else { return }
            switch operation {
            case let .installMonitoring(cycle, selection):
                try await perform(.monitoring, cycleID: cycle.id) {
                    try platform.install(cycle: cycle, selection: selection)
                }
                try await system.handle(.monitoringInstalled(cycleID: cycle.id))
            case let .releaseShield(cycleID):
                try await perform(.shield, cycleID: cycleID) { try platform.release(cycleID: cycleID) }
                try await system.handle(.accessReleased(cycleID: cycleID))
            case let .applyShield(cycleID, selection):
                try await perform(.shield, cycleID: cycleID) {
                    try platform.apply(selection: selection, cycleID: cycleID)
                }
                try await system.handle(.shieldApplied(cycleID: cycleID))
            }
        }
        throw LifecycleError.invalidTransition
    }

    private func perform(_ failure: RestrictionFailure, cycleID: UUID, effect: () throws -> Void) async throws {
        do {
            try effect()
        } catch ScreenTimeServiceError.earlyThreshold {
            try await reconcileRegistration()
            throw ScreenTimeServiceError.earlyThreshold
        } catch ScreenTimeServiceError.monitoringInterrupted {
            try await interrupt(cycleID: cycleID)
            throw ScreenTimeServiceError.monitoringInterrupted
        } catch {
            try await system.handle(.operationFailed(cycleID: cycleID, failure))
            throw error
        }
    }

    private func reconcileRegistration() async throws {
        guard let cycle = await system.currentCycle() else { return }
        let dashboard = await system.dashboard()
        guard dashboard.authorization == .approved, dashboard.policy.isEnabled,
              let intendedSelection = dashboard.selection else { return }
        let record = try platform.journal.read()
        guard !record.retiring else { return }
        guard let active = record.registration, active.cycleID == cycle.id, let selection = record.selection else {
            if await system.allowanceMayHaveOpened(cycleID: cycle.id) {
                try platform.apply(selection: intendedSelection, cycleID: cycle.id)
                try await system.closeInterruptedAllowance(cycleID: cycle.id)
                Self.logger.notice("Restored restrictions after a missing allowance record")
            } else if platform.backend.shieldStatus() != .applied,
                      dashboard.restriction == .restricted || dashboard.activeSession != nil {
                try platform.apply(selection: intendedSelection, cycleID: cycle.id)
            }
            return
        }

        if let threshold = active.threshold {
            // The store effect and journal confirmation can precede the host commit.
            // A bare intent does not prove the shield was released.
            if active.releaseRequested, !active.releaseConfirmed,
               await system.isAwaitingAccessRelease(cycleID: cycle.id) {
                try platform.reconcileThresholdShield(cycleID: cycle.id)
                try await system.closeInterruptedAllowance(cycleID: cycle.id)
                try platform.acknowledge(cycleID: cycle.id)
                Self.logger.notice("Restored restrictions after an unconfirmed release")
                return
            }
            if active.releaseConfirmed, await system.isAwaitingAccessRelease(cycleID: cycle.id) {
                if dashboard.restriction == .failed(.shield) { try await system.retryPendingOperation() }
                if await system.pendingOperation() == .releaseShield(cycleID: cycle.id) {
                    try await system.handle(.accessReleased(cycleID: cycle.id))
                }
            }
            if !active.thresholdAcknowledged { try await system.receiveThreshold(threshold) }
            if platform.backend.shieldStatus() != .applied || !active.thresholdAcknowledged {
                try platform.reconcileThresholdShield(cycleID: cycle.id)
            }
            if await system.pendingOperation() == .applyShield(cycleID: cycle.id, selection: selection.summary) {
                try await system.handle(.shieldApplied(cycleID: cycle.id))
            }
            if !active.thresholdAcknowledged { try platform.acknowledge(cycleID: cycle.id) }
            return
        }

        let mayHaveOpened = await system.allowanceMayHaveOpened(cycleID: cycle.id)
        if !mayHaveOpened, active.expired,
           (dashboard.restriction == .restricted || dashboard.activeSession != nil) {
            if platform.backend.shieldStatus() != .applied {
                try platform.reconcileExpiredShield(cycleID: cycle.id)
            }
            return
        }
        let expired = active.expired || platform.now() >= active.end
        let missing = try mayHaveOpened && !expired && !platform.backend.contains(active, selection: selection)
        guard expired || missing else { return }
        guard try platform.expire(activity: active.name) else {
            // A threshold arrived while checking the registration. Reconcile its receipt.
            try await reconcileRegistration()
            return
        }
        if try await system.renewUnreleasedAllowance(active) {
            Self.logger.notice("Prepared a fresh registration for an unreleased allowance")
        } else if mayHaveOpened {
            try await system.closeInterruptedAllowance(cycleID: cycle.id)
            Self.logger.notice("Restored restrictions and closed an interrupted allowance")
        }
    }

    private func interrupt(cycleID: UUID) async throws {
        try await system.handle(.operationFailed(cycleID: cycleID, .monitoringInterrupted))
        if let active = try platform.journal.read().registration, active.cycleID == cycleID {
            try platform.expire(activity: active.name)
        } else if let selection = await system.dashboard().selection {
            try platform.apply(selection: selection, cycleID: cycleID)
        }
    }
}
