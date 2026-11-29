import SwiftUI

/// The dominant element on Today: the available bank balance. Solid brand surface, no gradient.
struct BankPanel: View {
    let banked: Int?
    var pendingActivation: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.xs) {
            Text("Screen time bank")
                .font(EarnlyFont.secondary)
                .foregroundStyle(EarnlyColor.onBrand.opacity(0.92))
            balance
            Text(caption)
                .font(EarnlyFont.caption)
                .foregroundStyle(EarnlyColor.onBrand.opacity(0.92))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EarnlySpacing.lg)
        .background(EarnlyColor.brand, in: RoundedRectangle(cornerRadius: EarnlyGeometry.radiusLarge, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Screen time bank")
        .accessibilityValue(spokenValue)
        .accessibilityHint(caption)
        .accessibilityIdentifier("dashboard.bank")
    }

    @ViewBuilder private var balance: some View {
        if let banked {
            let text = DurationFormat.balance(seconds: banked)
            if banked < 3600 {
                HStack(alignment: .firstTextBaseline, spacing: EarnlySpacing.xxs) {
                    Text("\(banked / 60)").earnlyHeroNumber(baseSize: 48)
                    Text("min").font(EarnlyFont.sectionHeading)
                }
                .foregroundStyle(EarnlyColor.onBrand)
            } else {
                Text(text).earnlyHeroNumber(baseSize: 48).foregroundStyle(EarnlyColor.onBrand)
            }
        } else {
            Text("Unavailable").font(EarnlyFont.titleMedium).foregroundStyle(EarnlyColor.onBrand)
        }
    }

    private var caption: String {
        guard banked != nil else { return "Your balance will appear here once the screen time bank is connected." }
        if let pendingActivation, pendingActivation > 0 {
            return "\(DurationFormat.balance(seconds: pendingActivation)) earned is being activated and isn't counted here yet."
        }
        return "Earned by completing practice. Used automatically when your allowance runs out."
    }

    private var spokenValue: String {
        banked.map { DurationFormat.spoken(seconds: $0) } ?? "Unavailable"
    }
}

/// A quiet label-over-value pair used for allowance and restriction status.
struct DashboardFact<Value: View>: View {
    let label: String
    var caption: String?
    @ViewBuilder var value: () -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.xxs) {
            Text(label).font(EarnlyFont.secondary).foregroundStyle(EarnlyColor.inkSecondary)
            value()
            if let caption {
                Text(caption).font(EarnlyFont.caption).foregroundStyle(EarnlyColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// One historical statistic. nil renders as an em dash with a spoken "not available".
struct DashboardStat: View {
    let label: String
    let value: String?
    var spoken: String?

    var body: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.xxs) {
            Text(label).font(EarnlyFont.secondary).foregroundStyle(EarnlyColor.inkSecondary)
            Text(value ?? "—").font(EarnlyFont.stat)
                .foregroundStyle(value == nil ? EarnlyColor.inkSecondary : EarnlyColor.ink)
                .minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value == nil ? "Not available" : (spoken ?? value!))
    }
}

/// Two-up grid that collapses to one column at accessibility text sizes.
struct DashboardStatGrid<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: EarnlySpacing.lg, alignment: .topLeading)],
                  alignment: .leading, spacing: EarnlySpacing.lg, content: content)
    }
}

extension DashboardViewState.RestrictionStatus {
    var title: String {
        switch self {
        case .checking: return "Checking"
        case .settingUp: return "Setting up"
        case .unlockedMonitoring: return "Unlocked"
        case .restricted: return "Restricted"
        case .activatingEarnedTime: return "Activating"
        case .monitoringPaused: return "Paused"
        case .authorizationRequired: return "Access needed"
        case .monitoringUnavailable: return "Unavailable"
        }
    }

    var caption: String {
        switch self {
        case .checking: return "Checking status"
        case .settingUp: return "Confirming with iOS"
        case .unlockedMonitoring: return "Monitoring"
        case .restricted: return "Selected apps are restricted"
        case .activatingEarnedTime: return "Earned time pending"
        case .monitoringPaused: return "Not monitoring"
        case .authorizationRequired: return "Screen Time is off"
        case .monitoringUnavailable: return "Not monitoring"
        }
    }

    var symbol: String {
        switch self {
        case .unlockedMonitoring: return "lock.open"
        case .restricted: return "lock.fill"
        case .activatingEarnedTime, .settingUp, .checking: return "clock"
        case .monitoringPaused: return "pause.circle"
        case .authorizationRequired, .monitoringUnavailable: return "exclamationmark.triangle"
        }
    }

    var color: Color {
        switch self {
        case .unlockedMonitoring: return EarnlyColor.successText
        case .authorizationRequired, .monitoringUnavailable: return EarnlyColor.error
        default: return EarnlyColor.ink
        }
    }
}
