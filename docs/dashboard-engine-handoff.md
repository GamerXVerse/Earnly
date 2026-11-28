# Earnly dashboard engine handoff

## Branch and scope

- Integration base `650c4f568fc29bb4e56a43e7fe936d47a19a989d` on `integration/phase-2`. The dashboard UI branch pointed at the same SHA when inspected.
- Systems branch `feature/dashboard-engine`, in an isolated clone under the Codex workspace. The canonical Desktop checkout was inspected read-only, including the local Phase 2.5 functional audit and its uncommitted work.
- Shared integration changes are limited to `ScreenTimeService.swift` and `NativeScreenTimeService.swift`. The shield extension recovery copy also changed. The project, entitlements, signing configuration, IDs, deployment metadata, and dashboard views were left as committed on the base.

## Practice and the bank

The existing `EarnlySystem` actor remains the sole writer of the private learning file. The final valid answer commits the completed practice session and its reward in one atomic write. The session UUID keys the credit. Repeating a matching answer or requesting the reward again returns the saved result. A failed write leaves the previous attempt and credit state intact so the caller can retry. Each session captures the policy and question set at start. Its attempts and eligibility survive changes to monitoring and authorization.

Practice can start or resume while unlocked, shielded, banked, or paused. The same catalog and validation apply in each case. Setup and active profile changes require a valid full question set. For an older configuration with no valid set, no resumable session and no credit to redeem, foreground reconciliation retires Earnly monitoring. The user can change exams and set monitoring up again. The existing catalog defaults an empty profile to SAT. Unsupported PSAT-, ACT-, or AP-only profiles require a fuller catalog or a supported exam mix before enabling monitoring with the standard policy.

The bank is derived from the private ledger. Available credit equals cumulative earned credit minus committed allocations and the single outstanding reservation. Each reward transaction tracks how much of that session's credit has been allocated and how much has matching threshold evidence. A generation's reservation identifies its credit slices oldest first, so the current configured reward duration can span transactions earned under different reward policies. Native thresholds and persisted balances use integral minutes because existing product policies are minute-based. The dashboard exposes seconds. The active redemption chunk leaves headroom in the one-shot 24-hour schedule and retains any excess in the bank. Credits have no expiration or product cap. Initial allowances never enter the reward ledger.

## Monitoring and platform operations

The Device Activity Monitor callback checks both the generation and event name. It commits a receipt in the App Group journal and applies the named Earnly shield. The host replays the receipt and checks the shield. With available credit it reserves one chunk before making any platform call, installs a distinct one-shot generation, verifies the OS registration and releases only Earnly's named shield. The host commits the reservation as allocated after the journal records a verified release. Once confirmed, a subsequent threshold marks that generation's slices as observed consumption. Hosts and extensions coordinate receipts and shield effects under the existing App Group lock. DeviceActivity registration and stop calls run outside the lock so they cannot block callbacks waiting for that lock.

**Current foreground recovery.** On a device, the monitor records the threshold and temporarily shields. Opening Earnly reconciles the receipt and automatically uses available credit without asking for another session. The deferred work is recoverable from the durable receipt and ledger. A failed registration retains its reservation and the shield. Retry in Earnly reuses the same reservation. A known unreleased reservation can receive a fresh generation after its schedule expires. The shield explains where to reopen Earnly. Physical-device evidence is still needed for an extension-only re-registration path. Apple documents that registration can start callbacks immediately, and a Developer Forums report describes callback-context deadlocks when re-registering the same activity. That report does not establish that all registration from an extension fails. [Apple startMonitoring documentation](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter/startmonitoring(_:during:events:)) · [Apple Developer Forums report](https://developer.apple.com/forums/thread/761299)

The OS event uses the combined selected apps and sites with `includesPastActivity: false`. Earnly does not debit elapsed wall-clock time. A surviving registration is reused across process restart. Missing or expired registrations after possible exposure cause an interruption and a best-effort shield. An explicit retry can use other banked credit when the old generation's usage cannot be reconstructed. Selected apps can share an allowance, and Apple may implicitly include websites associated with selected apps and vice versa. [Apple event initializer](https://developer.apple.com/documentation/deviceactivity/deviceactivityevent/init(applications:categories:webdomains:threshold:includespastactivity:))

Pause, confirmed authorization revocation, successful selection replacement and schedule expiry can close an exposed allocation. An already exposed allocation stays in lifetime allocated accounting. Any matching durable threshold is recorded as consumption. If exact usage is unknown, no full refund or automatic reset is issued. An unexposed reservation can be removed safely on disablement or rearmed after expiry. If a release intent survived without confirmation, retirement conservatively preserves the debit because access might have opened before termination. Stopping monitoring never deletes unallocated credit, preferences, or practice history. Confirmed authorization revocation invalidates the opaque selection tokens and requires a repick. A transient authorization refresh preserves the generation and receipt.

A selection replacement stages a separate OS registration while the previous one remains authoritative. Registration or verification failure discards the candidate and keeps the previous selection and monitor. The candidate is promoted under the journal lock with a persisted handoff that the host adopts idempotently after a restart. Old callbacks cannot mutate the promoted generation. A previously unacknowledged threshold blocks promotion until it can be reconciled. Successful replacement starts a new configured initial allowance. Any previously allocated earned time keeps its original debit and observed-consumption status.

## Dashboard and service contract

`AppleScreenTimeEngine` and the host's `ScreenTimeServicing` facade are main-actor isolated. `EarnlySystem` is a Swift actor. All public snapshot, session, reward and generation value types are `Sendable`. The production contract is pull-based. Fetch after a successful command, after platform errors to display the durable result, and after foreground reconciliation. Use the current native facade instead of maintaining a second frontend balance.

```swift
// @MainActor public methods on AppleScreenTimeEngine
func dashboardSnapshot() async -> DashboardSnapshot
func startPractice() async throws -> PracticeSession
func resumePractice() async -> PracticeSession?
func submitAnswer(sessionID: UUID, questionID: String, answerID: String) async throws -> PracticeSession
func finishPractice(sessionID: UUID) async throws -> RewardTransaction
func appDidBecomeActive() async throws
func retry() async throws
func disable() async throws
func saveStudyProfile(_ profile: StudyProfile) async throws

// @MainActor method on the app's ScreenTimeServicing protocol
func dashboardSnapshot() async -> DashboardSnapshot?
```

The facade returns a snapshot for the native service and `nil` for services that only provide presentation fixtures or are disconnected. The existing `snapshot()` and `reconcile()` presentation APIs remain available. `dashboardSnapshot()` is nonthrowing and reports platform failures through status. It reads local and platform state but performs no recovery. Call `appDidBecomeActive()` or `reconcile()` for effects.

`startPractice()` returns an existing incomplete session or validates and persists a new one. `resumePractice()` reads the incomplete session without starting anything. `submitAnswer` validates question and answer identity and commits the reward on completion. `finishPractice` is idempotent for completed sessions and drives any eligible redemption. It may throw after the credit has committed. Practice methods can throw `PracticeError`, storage errors and `RewardError`; platform commands can also throw `LifecycleError`, `ScreenTimeServiceError` or `ScreenTimePersistenceError`. An overlapping host command can return `.operationInProgress`; reread once the other command completes. The facade translates errors through `ServiceFailure`.

| Snapshot properties | Swift type and meaning |
| --- | --- |
| `bankedSeconds`, `pendingActivationSeconds` | `Int`. Unallocated credit and credit reserved for activation, respectively. |
| `activeAllowanceSeconds` | `Int?`. Full size of the registered active allowance, whether initial or earned. |
| `monitoringGeneration` | `UsageCycle?`. Lifecycle generation, which can be configuring, interrupted, or restricted. |
| `remainingAllowanceSeconds`, `screenTimeSavedSeconds` | `Int?`. Currently unavailable. |
| `lifetimeEarnedSeconds`, `earnedTodaySeconds` | `Int`. All credits and credits in the current local calendar day. |
| `lifetimeAllocatedSeconds`, `confirmedEarnedUsageSeconds` | `Int`. Cumulative committed earned credit and the lower bound confirmed by earned allowance thresholds. |
| `totalQuestionsAnswered`, `correctAnswers`, `completedSessions`, `studyStreakDays` | `Int`. Real persisted study counts. |
| `accuracy` | `Double?`. Correct divided by all attempts, including attempts from incomplete sessions. `nil` before the first answer. |
| `requiredQuestions`, `rewardSeconds` | `Int`. Current configured policy. Existing sessions retain their own captured terms. |
| `canStartPractice`, `canResumePractice` | `Bool`. Eligibility to begin a new full set or to resume the incomplete one. |
| `recentRewards` | `[RewardTransaction]`. Up to 20 credits, newest first, with a stable UUID tie-break for identical dates. |
| `restrictionStatus` | `DashboardRestrictionStatus`. Derived from the existing lifecycle, authorization and platform verification. Cases are `.monitoring`, `.restricted`, `.activatingEarnedTime`, `.paused`, `.authorizationRequired`, and `.unavailable`. |

The previous snapshot fields remain available, including `authorization`, `restriction`, `policy`, `selection`, `studyProfile`, `activeSession`, `earnedMinutes`, `mostRecentThresholdMinutes`, `remainingMinutes`, and `provenance`. `mostRecentThresholdMinutes` can include an initial allowance. `RewardTransaction.earnedSeconds` and `.allocatedSeconds` expose transaction totals. `.consumedAtLeastMinutes` is optional and reports threshold-confirmed usage credited to that transaction.

## Historical analytics and migration

Study days are the local calendar days of valid session completion. A streak counts consecutive days ending today, or yesterday if the learner has yet to complete a session today. Timestamps are absolute. A time zone change re-buckets both reward dates and completed sessions in the current local calendar and can change the displayed streak and earned-today amount. Lifetime totals remain stable.

The native monitor yields threshold evidence. It has no exact remaining allowance or comparable historical selection-scoped baseline in this implementation. Apple's Device Activity Report extension renders usage in its own sandbox and cannot export sensitive report data to the host. Screen time saved remains unavailable. Earned time, allocated time, or shield duration never stand in for usage reduction. [Apple Device Activity Report documentation](https://developer.apple.com/documentation/deviceactivity/deviceactivityreport)

Learning schema v2 reads v1 in place and writes the upgraded representation on the next durable state mutation. It preserves preferences, sessions, old rewards, selection summaries, and recoverable lifecycle state. For old records, a confirmed activation means the whole old credit was allocated, and a recorded threshold means the whole old allowance reached its threshold. Existing unactivated credits remain available or reserved based on the old stage. A v1 completed session in the explicit pending or paused reward stage receives its missing credit once. Other unknown usage and historical dates are not reconstructed. The App Group journal still reads v1 and adds optional replacement and handoff fields. Opaque selection tokens remain in the App Group journal. Learning and reward history remain in private app storage.

## Verification

Run on Xcode 26.6 (17F113) with the iOS 26.5 iPhone 17 Pro simulator.

| Run | Result |
| --- | --- |
| `CLANG_MODULE_CACHE_PATH=/tmp/earnly-engine-module-cache swift test --disable-sandbox --cache-path /tmp/earnly-engine-spm-cache --config-path /tmp/earnly-engine-spm-config --security-path /tmp/earnly-engine-spm-security` | 43 passed. Tests use deterministic devices and clocks. |
| `xcodebuild -project Earnly.xcodeproj -scheme Earnly -configuration Debug -destination 'platform=iOS Simulator,id=8E7A2799-C901-41A2-BA13-AF48D9D08D40' -parallel-testing-enabled NO -testProductsPath <products> build-for-testing` then `xcodebuild -testProductsPath <products> -destination 'platform=iOS Simulator,id=8E7A2799-C901-41A2-BA13-AF48D9D08D40' -parallel-testing-enabled NO -resultBundlePath /tmp/earnly-dashboard-engine-final-tests.xcresult test-without-building` | 81 passed, zero failed or skipped, including UI tests. XcodeBuildMCP also supplied cache and diagnostics flags. |
| `xcodebuild -project Earnly.xcodeproj -scheme Earnly -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/earnly-dashboard-engine-release CODE_SIGNING_ALLOWED=NO build` | Passed. The Release app and embedded extensions built for iOS. The signed runtime is pending device validation. |

The initial sandboxed package invocation hit an unwritable Clang module cache. The redirected package command above passed. Both Xcode builds emitted four AppIntents metadata-skip warnings. Simulator test execution also logged destination and debugger-version diagnostics. The Release app binary excluded the Debug simulator service markers seen in the Debug binary. The build used the existing Release policy and project configuration.

Automated cases cover proactive and paused practice, duplicate answers and rewards, the three-generation transition through an empty bank, split-credit redemption, interruption and retry, selection replacement rollback, concurrent earning during redemption, legacy credit migration, and unavailable usage metrics. Apple-device usage, shields, callbacks and reboot behavior remain pending the manual procedure.

## Signed physical-device procedure

Use the native Earnly scheme on a test iPhone with Screen Time authorization and a full SAT set. If a signed Debug Rapid Testing Mode is available in the integration build, run the lifecycle with it too. The pinned base has Debug simulator fixtures and the production one-minute initial allowance. Keep the production reward policy intact. Record build, iOS version, times, generation changes, and shield outcomes, with any opaque data excluded.

1. Select YouTube and another entertainment app. Before reaching the initial allowance threshold, complete two valid practice sets. Confirm the bank and lifetime totals each rise by twenty minutes under the standard policy. Check that no restriction is applied during practice.
2. Use the two selected apps in turns. Spend some intervening time locked or in an unselected app. Confirm the initial threshold responds to combined selected use. Confirm unselected time alone has no effect.
3. At the first shield, open Earnly. Confirm the bank decreases by one chunk and the new generation unlocks. Check the new generation counts fresh selected use. Leave Earnly closed while using the next allowance.
4. Repeat at the next threshold. Confirm the last banked chunk is allocated, the bank reaches zero and lifetime earned stays unchanged. Exhaust the final allowance and confirm the normal shield stays applied after reopening Earnly.
5. Complete another valid session while restricted. Confirm one reward is persisted, a fresh registration is established and the shield releases.
6. Force-quit and reopen midway through an allowance and after a threshold. Verify the existing generation and stats survive, and receipts reconcile once. Repeat across midnight, a device restart, a selection change, voluntary disablement, and verified authorization revocation. Exact remaining time stays unavailable.
7. Exercise retry after registration failure with one pending reservation. For an interrupted exposed allowance, check the recovery path with additional banked credit, then without it. Confirm Earnly's pause removes its own shields and preserves the bank and study history.

## Changed files and integration

- Domain and storage in `Earnly/Core/{EarnlySystem,ScreenTimeCoordinator}.swift`, `Earnly/Data/LocalState.swift`, `Earnly/Domain/{Lifecycle,Restrictions,Rewards,Study}.swift`, and `Earnly/Infrastructure/LocalStateFile.swift`.
- Native integration in `Earnly/Infrastructure/ScreenTime/{AppleScreenTimeEngine,GenerationScreenTime,ScreenTimeJournal}.swift`, `Earnly/Integration/{ScreenTimeService,NativeScreenTimeService}.swift`, and the Shield Configuration extension source.
- Regression coverage in `EarnlyTests/Infrastructure/{NativeScreenTimeTests,PersistenceTests}.swift` and `EarnlyTests/Services/LifecycleTests.swift`. Existing cases for practice gating and post-final-answer recovery now assert the requested proactive and atomic completion semantics.
- The dashboard UI branch should bind its presentation adapter to the native snapshot, surface proactive and resumed practice, show banking on successful completion, and expose the foreground redemption and retry states. Reconcile overlapping native adapter changes from the two branches and the canonical checkout's local Debug reset work. A signed iPhone pass is required for DeviceActivity and ManagedSettings behavior before claiming device-verified background operation.
