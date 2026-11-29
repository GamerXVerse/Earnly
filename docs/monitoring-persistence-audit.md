# Earnly Screen Time monitoring persistence audit

November 28, 2026 · `integration/phase-2`

## Root cause

Earnly tracked each allowance with a unique, nonrepeating Device Activity registration. Its 24-hour window began about two minutes before registration. At interval end, the monitor extension recorded expiration and reapplied the shield. The host treated an expired or missing registration for an exposed allowance as a terminal interruption. The manual retry path could only proceed with unallocated credit, and the dashboard instructed users to turn restrictions off and select their apps again. An unused initial allowance that expired before release also lacked the renewal path available to reserved rewards.

The state transitions reproduce the symptoms with a deterministic backend. The Friday-to-Saturday incident was reported from TestFlight and was not reproduced on an iPhone during this audit. The report could also involve a missing registration, authorization loss, delayed callback delivery, or an iOS error. The prior UI did not reliably distinguish those conditions. The original interval was relative to registration time, so the observed failure does not establish that midnight triggered it.

## Implementation

- The host uses the existing persisted policy together with the configured lifecycle as its source of monitoring intent. Explicit disablement durably fences callbacks before stopping monitoring and clearing the shield. An authorization-loss cleanup has its own durable reason, including when interrupted and later resumed.
- Launch, foreground, Family Controls status changes, significant time changes, and successful configuration changes reconcile against the App Group journal and Device Activity. The host verifies the schedule and exact threshold event before releasing restrictions. A healthy registration retains its generation and accumulated use. A recoverable install or shield failure is retried on activation.
- An expired registration that never requested release can use a fresh generation with the same existing allowance or reservation. A missing registration at the same unreleased stage is also recoverable. A receipt from a retired generation cannot change the new generation.
- If an allowance may have opened and its usage cannot be verified, the host restores the shield and closes that window. An existing debit stays in the ledger. An ambiguous in-flight release is debited without marking it activated or recording verified consumption. Existing banked credits can fund the next generation through the existing reservation path. Without banked time, the user can earn the next allowance through normal practice. Midnight and relaunch do not earn time or grant a fresh initial allowance.
- The monitor extension shields a current allowance when its interval ends. A separate recurring calendar registration has no usage event. Its interval callbacks recheck the journal and can reapply a needed shield or close an unusable window without launching Earnly. Only the host issues a usable allowance and commits private reward state. New one-shot windows use fixed UTC components and elapsed duration, so a clock offset change does not change the configured use limit. Existing registrations are validated with their original time zone.
- In Settings and the dashboard, the UI exposes active, restoring, interrupted, authorization-required, and disabled states through the existing components. A transient interruption offers retry. A definitive revocation requires restoring access and choosing new tokens. Unified logs record authorization state, user intent changes, registration events, recovery outcomes, and rejected stale callbacks. The new messages omit tokens, selected app names, session IDs, and usage amounts.

## Persistence and migration

- Existing private state versions 1 and 2 retain their migration path. The new optional unverified-closure marker and unconfirmed-allocation counter decode as absent in older records. Existing ledger history, selections, policies, sessions, and streaks remain in place. An open, healthy allowance continues on its stored generation.
- The App Group journal uses its existing atomic file replacement and cross-process lock. The optional retirement reason distinguishes revocation cleanup from explicit disablement; legacy interrupted retirement markers use the private selection-refresh state. Corrupt and unsupported records keep their existing preservation behavior. Registration calls stay outside the file lock. Shield writes recheck the current generation under the lock.
- Apple voids opaque selection tokens on confirmed revocation. Earnly retains the intended policy and private configuration metadata, retires the invalid tokens, and asks the user to select apps again after restoring access. An allowance exposed before revocation stays debited, and reselecting apps restores the restrictions. [Apple FamilyActivitySelection documentation](https://developer.apple.com/documentation/familycontrols/familyactivityselection)

## Verification

| Check | Result |
| --- | --- |
| Swift package | 51 tests passed across four suites |
| Canonical Debug scheme on iPhone 17 Pro simulator, iOS 26.5 | Build passed. 47 XCTest unit tests, 51 Swift Testing tests, and 6 UI tests passed. |
| Canonical Release scheme for generic iOS device | Signed archive succeeded at `/tmp/Earnly-monitoring.xcarchive`. Strict signature verification passed. The host and all three embedded Screen Time extensions matched their original bundle identifiers and expected entitlements. |
| Physical iPhone | Unverified. Run the procedure below before TestFlight. |

Verification used Xcode 26.6 and the existing Earnly scheme. The checkout’s preceding local scheme edit and functional-audit draft were preserved. Project, signing, entitlement source, and Xcode Cloud files were left as found.

Deterministic coverage includes midnight and a DST offset change, preserved monitoring intent, missing and expired registrations, revoked authorization, partial retirement, a healthy registration with repeated activations, stale callbacks, concurrent host and extension work, existing persisted state, and reservation and reward integrity. Existing tests cover multiple earned generations and disablement. The native iOS API implementation compiled for simulator and device; the simulator tests use controlled adapters for Screen Time behavior.

## iPhone validation

1. Install the signed Debug build on a provisioned iPhone running iOS 17.4 or later. For an upgrade test, first create a selection, finish practice, and record the selection, allowance, bank balance, reward history, sessions, and streak in the prior build. Update in place to preserve that state.
2. On a fresh setup, approve Screen Time and select an individual entertainment app. Choose a small initial allowance. Spend part of it before midnight, quit Earnly, and spend the remainder afterward. Confirm the threshold shields the app, and that midnight gave no fresh time.
3. Leave Earnly closed through at least two days. After a normal expiry, use the iPhone and open the selected app directly. Confirm restrictions engage and remain in force. Repeat with an iPhone restart and first unlock. Capture the interval and checkpoint logs from Console; log delivery can be deferred until the device is in use.
4. Complete three practice sessions and use each resulting allowance until the apps are shielded again. Also bank time while a window is open. Let an exposed window expire, then open Earnly. Check that only previously unallocated credit can activate and that the expired allocation does not show verified use without a threshold receipt.
5. In the Xcode Debug scheme, add the launch argument `-earnly-short-monitoring-window` for a newly created registration. It creates a 17-minute interval with about 15 minutes remaining after registration. Avoid spending the configured threshold, quit Earnly, wait for the end, and open the selected app directly. Then open Earnly to verify recovery and compare balances. To exercise an explicitly missing registration on a development phone, use the debugger from the running Debug app to stop only the current one-shot Device Activity name while leaving the checkpoint registered. Reconcile on foreground and confirm the same conservative outcome. Confirm the existing healthy generation stays unchanged if the flag is added after installation.
6. Repeat a healthy-window test after changing the iPhone time zone mid-allowance. Verify that the configured usage threshold, selection, and historical totals are preserved.
7. In Earnly, turn off restrictions and repeat foreground, restart, and checkpoint scenarios. Confirm the shield stays clear and the bank remains. Separately revoke Screen Time access in iOS Settings while monitoring is enabled. Earnly should show authorization required, preserve the configuration and rewards, and restore with a user-initiated permission action and reselected apps.

## Apple API limits and release decision

Apple ties interval callbacks to device use. A suspended or killed app cannot run continuous reconciliation, and iOS can defer callbacks or withhold them after a restart or service failure. The checkpoint and one-shot callback provide independent chances to restore restrictions. If iOS delivers neither, the next host activation is the fallback. The host is also required to allocate a new banked reward. Public Device Activity APIs provide a threshold receipt and registration details, so a replaced registration cannot reconstruct partial use. An exposed window closed on expiry can lose its unused time. [Device Activity Center](https://developer.apple.com/documentation/deviceactivity/deviceactivitycenter), [interval end semantics](https://developer.apple.com/documentation/deviceactivity/deviceactivitymonitor/intervaldidend(for:)), [schedule and time zones](https://developer.apple.com/documentation/deviceactivity/deviceactivityschedule/nextinterval)

Apple documents that a fresh Authorization Center starts at `notDetermined` and that repeating individual authorization for an already approved app does not present the authorization sheet. On a cold launch with a previously approved configured lifecycle, Earnly makes one status refresh when needed. A resolved approved status skips the request. An unresolved refresh preserves the journal. A known denial or revocation requires user action. On a cold launch, the framework may expose only the unresolved initial value before the status refresh can distinguish retained approval from a permission change. [Authorization status](https://developer.apple.com/documentation/familycontrols/authorizationcenter/authorizationstatus), [individual authorization](https://developer.apple.com/documentation/familycontrols/authorizationcenter/requestauthorization(for:))

**NO-GO for a TestFlight upload until the iPhone checks pass**, especially unattended expiry, restart, and reauthorization. The signed local archive is suitable for the device checks. No upload was performed.

## Modified source files

- Host reconciliation and accounting — `Earnly/Core/ScreenTimeCoordinator.swift`, `Earnly/Core/EarnlySystem.swift`, `Earnly/Data/LocalState.swift`, `Earnly/Domain/Lifecycle.swift`, `Earnly/Domain/Rewards.swift`
- Platform and extension — `Earnly/Infrastructure/ScreenTime/{AppleScreenTimeBackend,AppleScreenTimeEngine,GenerationScreenTime,ScreenTimeJournal}.swift`, `EarnlyExtensions/DeviceActivityMonitor/EarnlyActivityMonitor.swift`
- Host lifecycle and status — `Earnly/ContentView.swift`, `Earnly/Integration/{AppModel,DashboardPresentation,ScreenTimeService}.swift`, `Earnly/Presentation/{Dashboard/DashboardComponents,Settings/SettingsDetailViews,Shared/MonitoringStatus}.swift`
- Regression coverage — `EarnlyTests/Infrastructure/NativeScreenTimeTests.swift`, `EarnlyTests/Presentation/NativeScreenTimeIntegrationTests.swift`
