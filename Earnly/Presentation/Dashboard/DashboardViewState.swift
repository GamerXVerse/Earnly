import Foundation

/// Frontend-owned presentation model for Today, Practice and Progress.
///
/// This is *not* a domain model. The systems layer owns the bank, the reward ledger and the
/// monitoring state; this struct is the single boundary through which those values reach the
/// views. Every value that can be unavailable is optional, so "unknown" is never drawn as zero.
/// See `DashboardViewStateAdapter` for the one place production values are supplied.
struct DashboardViewState: Equatable {

    /// Authoritative monitoring and restriction state. Never inferred from a completed session.
    enum RestrictionStatus: Equatable {
        case checking
        case settingUp
        case unlockedMonitoring
        case restricted
        case activatingEarnedTime
        case monitoringPaused
        case authorizationRequired
        case monitoringUnavailable
    }

    /// A remedial action for a status that needs the student's attention.
    enum RemedialAction: Equatable {
        case allowAccess, reviewAccess, chooseApps, reviewMonitoring, retry
    }

    enum Tone: Equatable { case neutral, success, warning }

    struct RecentReward: Identifiable, Equatable {
        let id: UUID
        let earnedAt: Date
        let rewardSeconds: Int
        let correct: Int
        let total: Int
    }

    struct SessionProgress: Equatable {
        var answered: Int
        var total: Int
        var fraction: Double { total > 0 ? min(1, Double(answered) / Double(total)) : 0 }
    }

    // MARK: Time

    /// Available, unallocated bank credit. Excludes minutes already allocated to the active
    /// allowance. nil when the bank service is not connected: never shown as 0.
    var bankedSeconds: Int?
    /// Configured length of the current allowance. Not remaining usage.
    var activeAllowanceSeconds: Int?
    /// Verified remaining usage. nil unless the platform supplied a trustworthy measurement.
    var remainingAllowanceSeconds: Int?
    /// Earned time whose activation has not been confirmed yet.
    var pendingActivationSeconds: Int?

    // MARK: History

    var lifetimeEarnedSeconds: Int?
    var earnedTodaySeconds: Int?
    var totalQuestionsAnswered: Int?
    var correctAnswers: Int?
    /// Ratio from 0 to 1. nil when no questions have been answered or it is unavailable.
    var accuracy: Double?
    var completedSessions: Int?
    var studyStreakDays: Int?
    var recentRewards: [RecentReward] = []

    // MARK: Practice

    var requiredQuestions: Int
    var rewardSeconds: Int
    var canStartPractice: Bool
    var canResumePractice: Bool
    var sessionProgress: SessionProgress?
    /// Plain-language reason practice cannot start. Shown only when `canStartPractice` is false.
    var practiceUnavailableReason: String?

    // MARK: Status

    var restrictionStatus: RestrictionStatus
    /// Headline for a notice about the status (for example a confirmed release or a failure).
    var statusTitle: String?
    var statusDetail: String?
    var statusTone: Tone = .neutral
    var remedialAction: (action: RemedialAction, title: String)?
    var isSimulated: Bool

    static func == (l: DashboardViewState, r: DashboardViewState) -> Bool {
        l.bankedSeconds == r.bankedSeconds && l.activeAllowanceSeconds == r.activeAllowanceSeconds
            && l.remainingAllowanceSeconds == r.remainingAllowanceSeconds
            && l.pendingActivationSeconds == r.pendingActivationSeconds
            && l.lifetimeEarnedSeconds == r.lifetimeEarnedSeconds && l.earnedTodaySeconds == r.earnedTodaySeconds
            && l.totalQuestionsAnswered == r.totalQuestionsAnswered && l.correctAnswers == r.correctAnswers
            && l.accuracy == r.accuracy && l.completedSessions == r.completedSessions
            && l.studyStreakDays == r.studyStreakDays && l.recentRewards == r.recentRewards
            && l.requiredQuestions == r.requiredQuestions && l.rewardSeconds == r.rewardSeconds
            && l.canStartPractice == r.canStartPractice && l.canResumePractice == r.canResumePractice
            && l.sessionProgress == r.sessionProgress && l.practiceUnavailableReason == r.practiceUnavailableReason
            && l.restrictionStatus == r.restrictionStatus && l.statusTitle == r.statusTitle && l.statusDetail == r.statusDetail && l.statusTone == r.statusTone
            && l.remedialAction?.action == r.remedialAction?.action
            && l.remedialAction?.title == r.remedialAction?.title && l.isSimulated == r.isSimulated
    }

    // MARK: Derived presentation

    var rewardMinutes: Int { rewardSeconds / 60 }

    var practiceActionTitle: String {
        canResumePractice ? "Resume practice" : "Practice & earn \(DurationFormat.short(seconds: rewardSeconds))"
    }

    var hasEarnedAnything: Bool { (lifetimeEarnedSeconds ?? 0) > 0 }
}

/// Natural time formatting: `0 min`, `25 min`, `1h 30m`.
enum DurationFormat {
    /// Balance style: "0 min", "25 min", "1h 30m", "2h".
    static func balance(seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// Compact style used inside buttons and stats: "10 min", "1h 30m", "2h 40m".
    static func short(seconds: Int) -> String { balance(seconds: seconds) }

    /// Compact stat style without a space-separated unit: "10m", "1h 30m".
    static func stat(seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// Spoken form for VoiceOver: "1 hour 30 minutes".
    static func spoken(seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        let h = minutes / 60, m = minutes % 60
        var parts: [String] = []
        if h > 0 { parts.append(h == 1 ? "1 hour" : "\(h) hours") }
        if m > 0 || h == 0 { parts.append(m == 1 ? "1 minute" : "\(m) minutes") }
        return parts.joined(separator: " ")
    }

    static func percent(_ ratio: Double) -> String { "\(Int((ratio * 100).rounded()))%" }
}

/// Callbacks the views use to act. Views never mutate the bank or monitoring state.
struct DashboardActions {
    var startPractice: () -> Void = {}
    var resumePractice: () -> Void = {}
    var openSettings: () -> Void = {}
    var remedy: (DashboardViewState.RemedialAction) -> Void = { _ in }
    var refresh: () async -> Void = {}
}
