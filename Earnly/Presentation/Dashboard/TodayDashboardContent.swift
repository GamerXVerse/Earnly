import SwiftUI

/// Presentation-only Today content. It renders a `DashboardViewState` and calls
/// `DashboardActions`; it holds no bank, reward or monitoring logic.
struct TodayDashboardContent: View {
    let state: DashboardViewState
    let actions: DashboardActions
    var isBusy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            BankPanel(banked: state.bankedSeconds, pendingActivation: state.pendingActivationSeconds)
                .padding(.top, EarnlySpacing.lg)

            statusRow.padding(.top, EarnlySpacing.lg)

            if state.statusTitle != nil || state.statusDetail != nil {
                notice.padding(.top, EarnlySpacing.md)
            }

            practiceSection.padding(.top, EarnlySpacing.lg)

            EarnlyDivider().padding(.vertical, EarnlySpacing.xl)
            progress
        }
        .earnlyAnimation(EarnlyMotion.standard, value: state)
    }

    // MARK: Header

    private var header: some View {
        HStack {
            EarnlyWordmark(size: 28)
            if state.isSimulated { EarnlyPreviewTag(text: "Simulated").padding(.leading, EarnlySpacing.xs) }
            Spacer()
            Button(action: actions.openSettings) {
                Image(systemName: "gearshape").font(.body).foregroundStyle(EarnlyColor.ink)
                    .frame(width: EarnlyGeometry.minTouchTarget, height: EarnlyGeometry.minTouchTarget)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Settings")
        }
        .padding(.top, EarnlySpacing.xxs)
    }

    // MARK: Allowance and restriction status

    private var statusRow: some View {
        HStack(alignment: .top, spacing: EarnlySpacing.lg) {
            DashboardFact(label: "Current allowance", caption: allowanceCaption) {
                Text(allowanceValue).font(EarnlyFont.stat)
                    .foregroundStyle(state.activeAllowanceSeconds == nil ? EarnlyColor.inkSecondary : EarnlyColor.ink)
                    .minimumScaleFactor(0.7).lineLimit(1)
            }
            DashboardFact(label: "App restrictions", caption: state.restrictionStatus.caption) {
                Label(state.restrictionStatus.title, systemImage: state.restrictionStatus.symbol)
                    .font(EarnlyFont.bodyEmphasis)
                    .foregroundStyle(state.restrictionStatus.color)
                    .minimumScaleFactor(0.8).lineLimit(2)
            }
            .accessibilityIdentifier("dashboard.status")
        }
    }

    private var allowanceValue: String {
        if let remaining = state.remainingAllowanceSeconds { return DurationFormat.balance(seconds: remaining) }
        if let configured = state.activeAllowanceSeconds { return DurationFormat.balance(seconds: configured) }
        return "None"
    }

    /// The configured duration is never presented as remaining time.
    private var allowanceCaption: String? {
        if let remaining = state.remainingAllowanceSeconds, let configured = state.activeAllowanceSeconds {
            _ = remaining
            return "remaining of \(DurationFormat.balance(seconds: configured))"
        }
        if state.activeAllowanceSeconds != nil { return "Configured. Remaining time isn't measured." }
        return nil
    }

    private var notice: some View {
        let kind: EarnlyStatusMessage.Kind
        switch state.statusTone {
        case .neutral: kind = .info
        case .success: kind = .success
        case .warning: kind = .warning
        }
        return EarnlyStatusMessage(kind: kind, title: state.statusTitle, text: state.statusDetail ?? "")
    }

    // MARK: Practice

    @ViewBuilder private var practiceSection: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.sm) {
            if let progress = state.sessionProgress, state.canResumePractice {
                VStack(alignment: .leading, spacing: EarnlySpacing.xxs) {
                    Text("\(progress.answered) of \(progress.total) questions answered")
                        .font(EarnlyFont.secondary).foregroundStyle(EarnlyColor.inkSecondary)
                    EarnlyProgressBar(value: progress.fraction, accessibilityLabel: "Practice session progress")
                }
            }
            if state.canStartPractice || state.canResumePractice {
                EarnlyButton(title: state.practiceActionTitle, trailingSymbol: "arrow.right") {
                    state.canResumePractice ? actions.resumePractice() : actions.startPractice()
                }
                .accessibilityIdentifier("dashboard.practice")
                Text("Answer \(state.requiredQuestions) questions to earn \(DurationFormat.balance(seconds: state.rewardSeconds)).")
                    .font(EarnlyFont.caption).foregroundStyle(EarnlyColor.inkSecondary)
            }
            if let remedy = state.remedialAction {
                EarnlyButton(title: remedy.title, trailingSymbol: remedy.action == .retry ? nil : "arrow.right",
                             kind: state.canStartPractice || state.canResumePractice ? .secondary : .primary) {
                    actions.remedy(remedy.action)
                }
                .disabled(isBusy)
                .accessibilityIdentifier("dashboard.remedy")
            }
            if let reason = state.practiceUnavailableReason {
                Text(reason).font(EarnlyFont.secondary).foregroundStyle(EarnlyColor.inkSecondary)
            }
        }
    }

    // MARK: Progress

    @ViewBuilder private var progress: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.md) {
            EarnlySectionHeader("Your progress")
            if state.totalQuestionsAnswered != nil || state.hasEarnedAnything {
                DashboardStatGrid {
                    DashboardStat(label: "Lifetime time earned",
                                  value: state.lifetimeEarnedSeconds.map(DurationFormat.stat(seconds:)),
                                  spoken: state.lifetimeEarnedSeconds.map(DurationFormat.spoken(seconds:)))
                    DashboardStat(label: "Questions answered", value: state.totalQuestionsAnswered.map(String.init))
                    DashboardStat(label: "Practice accuracy", value: state.accuracy.map(DurationFormat.percent))
                    DashboardStat(label: "Study streak",
                                  value: state.studyStreakDays.map { $0 == 1 ? "1 day" : "\($0) days" })
                }
            } else {
                Text("Complete your first practice session to start your history.")
                    .font(EarnlyFont.secondary).foregroundStyle(EarnlyColor.inkSecondary)
            }
        }
    }
}
