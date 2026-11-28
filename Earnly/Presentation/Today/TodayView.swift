import SwiftUI

/// Today. A thin wrapper: it builds `DashboardViewState` through the adapter and wires actions
/// to the router and `AppModel`. Rendering lives in `TodayDashboardContent`.
struct TodayView: View {
    @Environment(AppModel.self) private var model
    @Environment(AppRouter.self) private var router

    var body: some View {
        NavigationStack {
            ScrollView {
                TodayDashboardContent(state: model.dashboardState, actions: actions, isBusy: model.isRetrying)
                    .padding(.horizontal, EarnlySpacing.screenMargin)
                    .padding(.bottom, EarnlySpacing.xl)
            }
            .refreshable { await model.reconcile() }
            .background(EarnlyColor.canvas)
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private var actions: DashboardActions {
        DashboardActions(
            startPractice: { router.startPractice() },
            resumePractice: { router.startPractice() },
            openSettings: { router.select(.settings) },
            remedy: { action in
                switch action {
                case .allowAccess, .reviewAccess: router.open(.permissions)
                case .chooseApps: router.open(.activities)
                case .reviewMonitoring: router.open(.monitoring)
                case .retry: Task { await model.retryPendingOperation() }
                }
            },
            refresh: { await model.reconcile() })
    }
}

#if DEBUG
@MainActor private func previewToday(_ fixture: DevelopmentFixture) -> some View {
    let model = AppModel(service: DevelopmentScreenTimeService(fixture: fixture, latency: .zero), profile: .sample, hasCompletedOnboarding: true, defaults: nil)
    return TodayView().environment(model).environment(AppRouter()).task { await model.refreshSnapshot() }
}
#Preview("Today: allowance active") { previewToday(.allowanceActiveWithHistory) }
#Preview("Today: restricted") { previewToday(.thresholdReached) }
#Preview("Today: release failed") { previewToday(.releaseFailure) }
#Preview("Today: authorization denied") { previewToday(.authorizationDenied) }
#endif
