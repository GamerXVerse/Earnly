#if os(iOS) && !targetEnvironment(macCatalyst)
import FamilyControls
import Foundation
import ManagedSettings

/// Main-actor entry point for the host and the system picker. Platform effects are serialized
/// by the coordinator. Use a private host URL for learning history and the registered App Group
/// for the Screen Time journal.
@MainActor
public final class AppleScreenTimeEngine {
    public let system: EarnlySystem
    private let backend: AppleScreenTimeBackend
    private let coordinator: ScreenTimeCoordinator
    private let journal: ScreenTimeJournal

    public init(fileURL: URL, appGroupIdentifier: String, hostBundleIdentifier: String) throws {
        guard Bundle.main.bundleIdentifier == hostBundleIdentifier, !hostBundleIdentifier.isEmpty else {
            throw ScreenTimeServiceError.invalidHostConfiguration
        }
        let journal = try AppleScreenTimeContainer.journal(group: appGroupIdentifier)
        let backend = AppleScreenTimeBackend(hostBundleIdentifier: hostBundleIdentifier)
        let system = try EarnlySystem(fileURL: fileURL, provenance: .observed)
        self.system = system
        self.backend = backend
        self.journal = journal
        let duration: TimeInterval
        #if DEBUG
        duration = ProcessInfo.processInfo.arguments.contains("-earnly-short-monitoring-window") ? 17 * 60 : 24 * 60 * 60
        #else
        duration = 24 * 60 * 60
        #endif
        coordinator = ScreenTimeCoordinator(
            system: system, authorization: AppleIndividualAuthorization(),
            platform: GenerationScreenTime(journal: journal, backend: backend, now: Date.init, windowDuration: duration)
        )
    }

    public func dashboard() async -> NativeDashboard { await coordinator.dashboard() }
    public func dashboardSnapshot() async -> DashboardSnapshot { await coordinator.dashboard().dashboard }

    public func startPractice() async throws -> PracticeSession { try await system.startPractice() }
    public func resumePractice() async -> PracticeSession? { await system.resumePractice() }
    public func submitAnswer(sessionID: UUID, questionID: String, answerID: String) async throws -> PracticeSession {
        try await system.submitAnswer(sessionID: sessionID, questionID: questionID, answerID: answerID)
    }

    public func saveStudyProfile(_ profile: StudyProfile) async throws {
        try await coordinator.saveStudyProfile(profile)
    }

    @discardableResult
    public func requestAuthorization() async throws -> AuthorizationState {
        try await coordinator.requestAuthorization()
    }

    public func appDidBecomeActive() async throws { try await coordinator.activate() }

    /// Read a draft for FamilyActivityPicker. A cancelled draft never reaches configure.
    public func pickerSelection() throws -> FamilyActivitySelection {
        let current = try journal.read()
        guard let record = current.selection else { return FamilyActivitySelection() }
        var selection = try backend.selection(from: record)
        if let token = AppleScreenTimeBackend.hostToken(from: current.hostShieldExclusion) {
            selection.applicationTokens.remove(token)
        }
        return selection
    }

    public func setUnconfiguredAllowance(_ allowance: InitialAllowance) async throws {
        try await coordinator.setUnconfiguredAllowance(allowance)
    }

    public func configure(policy: ScreenTimePolicy, selection: FamilyActivitySelection) async throws {
        guard #available(iOS 17.4, *) else { throw ScreenTimeServiceError.unsupportedOS }
        let stored = try backend.selectionRecord(selection, excludingHost: journal.read().hostShieldExclusion)
        try await coordinator.configure(policy: policy, selection: stored)
    }

    @discardableResult
    public func finishPractice(sessionID: UUID) async throws -> RewardTransaction {
        try await coordinator.finishPractice(sessionID: sessionID)
    }

    public func retry() async throws { try await coordinator.retry() }
    public func disable() async throws { try await coordinator.disable() }

    #if DEBUG
    public func resetDevelopmentData() async throws { try await coordinator.resetDevelopmentData() }
    #endif
}

/// Called by the existing Shield Configuration extension if iOS shields Earnly itself.
public enum AppleHostShieldRecovery {
    public static func recover(_ application: Application, appGroupIdentifier: String, hostBundleIdentifier: String)
        -> Bool {
        guard application.bundleIdentifier == hostBundleIdentifier else { return false }
        let backend = AppleScreenTimeBackend(hostBundleIdentifier: hostBundleIdentifier)
        return backend.recoverHostShield(for: application, journal: try? AppleScreenTimeContainer.journal(group: appGroupIdentifier))
    }
}

enum AppleScreenTimeContainer {
    static func journal(group: String) throws -> ScreenTimeJournal {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw ScreenTimePersistenceError.containerUnavailable
        }
        return ScreenTimeJournal(directory: container.appendingPathComponent("EarnlyScreenTime", isDirectory: true))
    }
}

/// Synchronous entry points keep extension work within the framework callback lifetime.
/// The host reconciles Family Controls authorization before configuring monitoring.
/// A fresh monitor process uses the system callback and the journal's generation
/// check. AuthorizationCenter's initial value is not a reliable gate in this process.
public struct AppleScreenTimeMonitorBridge: Sendable {
    private let platform: GenerationScreenTime

    public init(appGroupIdentifier: String, hostBundleIdentifier: String) throws {
        platform = GenerationScreenTime(
            journal: try AppleScreenTimeContainer.journal(group: appGroupIdentifier),
            backend: AppleScreenTimeBackend(hostBundleIdentifier: hostBundleIdentifier), now: Date.init
        )
    }

    public func claimThresholdWarning(activity: String, event: String) throws -> Int? {
        try platform.claimWarning(activity: activity, event: event)
    }

    public func thresholdReached(activity: String, event: String) throws -> Bool {
        try platform.threshold(activity: activity, event: event, reachedAt: Date())
    }

    public func intervalStarted(activity: String) throws {
        try platform.checkpoint(activity: activity)
    }

    public func intervalEnded(activity: String) throws {
        if activity == GenerationScreenTime.checkpointActivity {
            try platform.checkpoint(activity: activity)
        } else {
            try platform.expire(activity: activity)
        }
    }
}
#endif
