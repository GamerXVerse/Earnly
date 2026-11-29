import EarnlySystems
import SwiftUI
import Charts

/// Progress from verified reward records. Lifetime earned and the current bank balance are
/// different values: spending banked minutes never reduces what the student has earned.
struct ProgressOverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ProgressContent(state: model.dashboardState, examPerformance: model.examPerformance)
    }
}

/// Presentation-only so every state can be previewed without a service.
struct ProgressContent: View {
    let state: DashboardViewState
    var examPerformance: [ExamPerformance] = []

    private struct DayTotal: Identifiable {
        let day: Date
        let minutes: Int
        var id: Date { day }
    }

    private var days: [DayTotal] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: state.recentRewards) { cal.startOfDay(for: $0.earnedAt) }
        return grouped.map { DayTotal(day: $0.key, minutes: $0.value.map(\.rewardSeconds).reduce(0, +) / 60) }
            .sorted { $0.day < $1.day }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: EarnlySpacing.xl) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Progress").font(EarnlyFont.pageTitle).foregroundStyle(EarnlyColor.ink)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if state.isSimulated { EarnlyPreviewTag(text: "Simulated") }
                    }
                    if state.completedSessions == nil && state.lifetimeEarnedSeconds == nil {
                        unavailable
                    } else if !state.hasEarnedAnything && (state.totalQuestionsAnswered ?? 0) == 0 {
                        emptyState
                    } else {
                        content
                    }
                }
                .padding(.horizontal, EarnlySpacing.screenMargin)
                .padding(.top, EarnlySpacing.md)
                .padding(.bottom, EarnlySpacing.xl)
            }
            .background(EarnlyColor.canvas)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.xl) {
            VStack(alignment: .leading, spacing: EarnlySpacing.md) {
                EarnlySectionHeader("Screen time")
                DashboardStatGrid {
                    DashboardStat(label: "Lifetime earned", value: state.lifetimeEarnedSeconds.map(DurationFormat.stat(seconds:)),
                                  spoken: state.lifetimeEarnedSeconds.map(DurationFormat.spoken(seconds:)))
                    DashboardStat(label: "Earned today", value: state.earnedTodaySeconds.map(DurationFormat.stat(seconds:)),
                                  spoken: state.earnedTodaySeconds.map(DurationFormat.spoken(seconds:)))
                    DashboardStat(label: "In your bank now", value: state.bankedSeconds.map(DurationFormat.stat(seconds:)),
                                  spoken: state.bankedSeconds.map(DurationFormat.spoken(seconds:)))
                }
                Text("Lifetime earned counts every minute you've earned. It doesn't go down when you spend your bank.")
                    .font(EarnlyFont.caption).foregroundStyle(EarnlyColor.inkSecondary)
            }

            EarnlyDivider()

            VStack(alignment: .leading, spacing: EarnlySpacing.md) {
                EarnlySectionHeader("Practice")
                DashboardStatGrid {
                    DashboardStat(label: "Sessions completed", value: state.completedSessions.map(String.init))
                    DashboardStat(label: "Questions answered", value: state.totalQuestionsAnswered.map(String.init))
                    DashboardStat(label: "Correct answers", value: state.correctAnswers.map(String.init))
                    DashboardStat(label: "Accuracy", value: state.accuracy.map(DurationFormat.percent))
                    DashboardStat(label: "Study streak", value: state.studyStreakDays.map { $0 == 1 ? "1 day" : "\($0) days" })
                }
            }

            if !examPerformance.isEmpty { examBreakdown }

            if days.count > 1 { chart }

            EarnlyDivider()

            VStack(alignment: .leading, spacing: 0) {
                EarnlySectionHeader("Recent rewards").padding(.bottom, EarnlySpacing.xs)
                ForEach(state.recentRewards.prefix(10)) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: EarnlySpacing.xxs) {
                            Text(entry.earnedAt.formatted(.dateTime.weekday(.wide).month().day()))
                                .font(EarnlyFont.bodyEmphasis).foregroundStyle(EarnlyColor.ink)
                            Text("\(entry.correct) of \(entry.total) correct")
                                .font(EarnlyFont.secondary).foregroundStyle(EarnlyColor.inkSecondary)
                        }
                        Spacer()
                        Text("+\(DurationFormat.balance(seconds: entry.rewardSeconds))").font(EarnlyFont.bodyEmphasis.monospacedDigit())
                            .foregroundStyle(EarnlyColor.successText)
                    }
                    .padding(.vertical, EarnlySpacing.sm)
                    .frame(minHeight: EarnlyGeometry.minTouchTarget)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(entry.earnedAt.formatted(.dateTime.weekday(.wide).month().day()))
                    .accessibilityValue("Earned \(DurationFormat.spoken(seconds: entry.rewardSeconds)). \(entry.correct) of \(entry.total) correct.")
                    EarnlyDivider()
                }
            }
        }
    }

    private var examBreakdown: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.sm) {
            EarnlySectionHeader("Accuracy by exam and domain")
            ForEach(examPerformance.filter { $0.skill == nil }) { domain in
                DisclosureGroup {
                    ForEach(examPerformance.filter {
                        $0.exam == domain.exam && $0.section == domain.section && $0.domain == domain.domain && $0.skill != nil
                    }) { skill in
                        Text("\(skill.skill ?? "") · \(skill.correct) of \(skill.answered) correct")
                            .font(EarnlyFont.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } label: {
                    Text("\(domain.exam.title) · \(domain.section) · \(domain.domain) · \(domain.correct) of \(domain.answered) correct")
                        .font(EarnlyFont.body)
                }
                .padding(.vertical, EarnlySpacing.xs)
            }
        }
    }

    private var chart: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.sm) {
            EarnlySectionHeader("Minutes earned per day")
            Chart(days) { day in
                BarMark(x: .value("Day", day.day, unit: .day), y: .value("Minutes earned", day.minutes))
                    .foregroundStyle(EarnlyColor.brand)
                    .cornerRadius(2)
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(EarnlyColor.separator)
                    AxisValueLabel().foregroundStyle(EarnlyColor.inkSecondary)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated)).foregroundStyle(EarnlyColor.inkSecondary)
                }
            }
            .frame(height: 160)
            .accessibilityLabel("Minutes earned per day")
            .accessibilityValue(days.map { "\($0.day.formatted(.dateTime.weekday(.wide))) \($0.minutes) minutes" }.joined(separator: ", "))
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: EarnlySpacing.md) {
            Text("No practice yet").font(EarnlyFont.sectionHeading).foregroundStyle(EarnlyColor.ink)
            Text("Finish your first practice session and your earned time will show up here.")
                .font(EarnlyFont.body).foregroundStyle(EarnlyColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, EarnlySpacing.md)
    }

    private var unavailable: some View {
        EarnlyStatusMessage(kind: .info, title: "History unavailable",
                            text: "Earnly can't read your practice history right now.")
    }
}

#if DEBUG
#Preview("Progress: history") { ProgressContent(state: DashboardPreviewFixtures.positiveBank) }
#Preview("Progress: first time") { ProgressContent(state: DashboardPreviewFixtures.firstTime) }
#Preview("Progress: dark") { ProgressContent(state: DashboardPreviewFixtures.positiveBank).preferredColorScheme(.dark) }
#endif
