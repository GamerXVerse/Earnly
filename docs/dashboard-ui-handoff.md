# Dashboard UI handoff

- **Base commit:** `650c4f5` (tip of `integration/phase-2`, committed state; the integration worktree had uncommitted edits that are not included)
- **Branch:** `feature/dashboard-ui` (worktree `~/Desktop/Earnly/earnly-dashboard-ui`)
- **Status:** presentation layer complete. **Not fully functional until the systems adapter is connected**: the bank balance and study streak are `nil` and render as "Unavailable" / "—", never as zero.

## Design decisions
- Existing tokens only (brand purple, mint, ink, canvas). The bank is one solid brand panel (no gradient); everything else is flat text with hairline dividers.
- Hierarchy: bank → allowance + restriction status → one primary action → four progress stats.
- Removed the headline/subtitle, the exam row and the rules row from Today (filler or duplicated elsewhere).
- Allowance shows the *configured* duration with "Remaining time isn't measured." Remaining is shown only when `remainingAllowanceSeconds` is supplied. No countdown exists.
- Unlocked is shown only when the service stage is `.available`; a finished session shows "Activating" until release is confirmed.

## Screens and components
`Earnly/Presentation/Dashboard/`: `DashboardViewState` (+ `DurationFormat`, `DashboardActions`), `DashboardViewStateAdapter`, `DashboardComponents` (BankPanel, DashboardFact/Stat/StatGrid), `TodayDashboardContent`, `DashboardPreviewFixtures` (DEBUG; 11 states + dark + large type).
Modified: `TodayView` (thin wrapper), `ProgressOverviewView` (+ `ProgressContent`), `PracticeHomeView`, `PracticeSessionView`, `SessionCompleteView` (bank balance line, "Practice again"), `PracticeFlowModel` (`startedWhileRestricted`).

## Presentation model fields
All requested fields exist. Optional (nil = unavailable): `bankedSeconds`, `activeAllowanceSeconds`, `remainingAllowanceSeconds`, `lifetimeEarnedSeconds`, `earnedTodaySeconds`, `totalQuestionsAnswered`, `correctAnswers`, `accuracy`, `completedSessions`, `studyStreakDays`. Extras: `pendingActivationSeconds`, `sessionProgress`, `practiceUnavailableReason`, `statusTitle/Detail/Tone`, `remedialAction`, `isSimulated`. Extra statuses `.checking`, `.settingUp`.

## Production integration points (systems agent)
1. `DashboardBankFacts` / `AppModel.dashboardBankFacts` (currently `nil`) in `DashboardViewStateAdapter.swift`: supply `bankedSeconds` (excluding the active allowance) and `studyStreakDays`. Alternatively add fields to `ServiceSnapshot` and read them in `DashboardViewStateAdapter.make`.
2. `DashboardCapabilities.proactivePractice` (currently `false`): set `true` once `startPractice()` is allowed while apps are accessible and the reward goes to the bank. Until then Today offers practice only while restricted.
3. History sums (lifetime, today, questions, correct, accuracy, sessions) are derived from `ServiceSnapshot.earnedMinutes` / `rewardHistory`. Replace with authoritative analytics values if they differ.
4. Deposit confirmation: `SessionCompleteView` shows the bank *balance* after a proactive session, not a claimed deposit. Add a `RewardOutcome` case for "deposited" and use it for deposit/activation copy.
5. Callbacks used by the views: start/resume practice (`AppRouter.startPractice`), open settings, remedies (`router.open`, `retryPendingOperation`), refresh (`AppModel.reconcile`, pull-to-refresh).

## Shared-file changes
- `Earnly.xcodeproj/project.pbxproj`: regenerated with XcodeGen for the new files.
- `Integration/ScreenTimeService.swift`: `.practiceUnavailable` message no longer says apps must be restricted.
- `Integration/PracticeFlowModel.swift`, `Navigation/MainTabView.swift`: small additions (above / "Practice again").
- `EarnlyUITests`: selectors updated for the new copy/identifiers (`dashboard.practice`, `dashboard.bank`, `dashboard.status`); no assertions removed.

## Tests (iPhone 17 Pro simulator)
Unit: 45 passed, 0 failed (includes 12 new `DashboardViewStateTests`). UI: 5 passed, 0 failed. Visually checked Today in simulator (allowance active, restricted).
Not done: dark mode / Dynamic Type / iPhone SE inspected only via previews defined, not screenshotted; VoiceOver not run on device.

## Remaining
Wire items 1–4; verify on device; run full package-scheme systems tests after merge.
