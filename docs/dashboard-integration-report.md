# Earnly dashboard integration report

## Branches and publication

| Work | Branch | Commit |
| --- | --- | --- |
| Original integration base | `integration/phase-2` | `650c4f568fc29bb4e56a43e7fe936d47a19a989d` |
| Dashboard frontend | `feature/dashboard-ui` | `48c2f79447e8f0f0e9bc1a7dea328a1df5e22fd4` |
| Screen-time bank engine | `feature/dashboard-engine` | `e40e3a20c5a39f58d884a8301b0897e26e71c886` |
| Tested integrated implementation | `integration/phase-2` | `69d63b9cd5547103e92275876fe50f66e4e45a0a` |

GitHub accepted the engine branch and the integrated implementation. The integration tip was verified directly against the remote after the implementation push. This report is a documentation follow-up to that commit. Both feature commits are ancestors of the integrated implementation and both remote feature branches remain available. [Integrated implementation](https://github.com/GamerXVerse/Earnly/commit/69d63b9cd5547103e92275876fe50f66e4e45a0a) · [Integration branch](https://github.com/GamerXVerse/Earnly/tree/integration/phase-2)

## Merge and local work

The systems branch was merged first in `8f8fa2c`, then the UI branch in `7591ef7`. Git merged the overlapping service protocol edits automatically. The service keeps the native snapshot API and the updated practice error text. The project-file reconciliation kept the original canonical package, product references, and target IDs and added only the dashboard group, five app sources, and one test source from the UI branch.

The canonical checkout started with 15 modified files and one untracked audit. Stash checkpoint `fdea030be30b2c99eb9ba0d4f6652b1b1185ddb9` preserves all original contents. The reviewed Debug-only reset across the app, engine, journal, and tests was reapplied cleanly and committed separately in `612b860`. The local scheme formatting and untracked `docs/phase-2-functional-audit.md` were restored locally from the checkpoint and excluded from the push.

## Canonical project and archive

Open `~/Desktop/Earnly/earnly-integration/Earnly.xcodeproj`. This is the sole authoritative project and contains the full integrated application. Its `Earnly` scheme runs the native app in Debug and archives in Release. `Earnly Demo` opts into simulator fixtures in Debug. The app target and three extension targets remain at iOS deployment target 17.0. Native fresh-usage monitoring still requires the existing iOS 17.4+ API. XcodeGen 2.46.0 resolved the unchanged `project.yml` and included extension targets. The resolved source roots cover the new app and test files. Canonical project membership and archive products were verified without regenerating a second project.

| Target | Bundle identifier | Signed App Group |
| --- | --- | --- |
| Earnly | `com.earnly-testing-secure.app` | `group.com.earnly-testing-secure.app` |
| EarnlyDeviceActivityMonitor | `com.earnly-testing-secure.app.DeviceActivityMonitor` | `group.com.earnly-testing-secure.app` |
| EarnlyShieldConfiguration | `com.earnly-testing-secure.app.ShieldConfiguration` | `group.com.earnly-testing-secure.app` |
| EarnlyShieldAction | `com.earnly-testing-secure.app.ShieldAction` | None |

The signed archive verified Family Controls for all four binaries, three embedded extensions, original bundle IDs, and target-specific App Group membership. The Xcode Cloud post-archive validator passed for the original extension declarations, display names and version metadata. The existing signing and Xcode Cloud configuration were retained. The archive used local development signing. Distribution export and TestFlight upload were outside this run.

## Production dashboard and reward behavior

The native adapter attaches `EarnlySystems.DashboardSnapshot` to the app's service snapshot on every refresh. Today and Progress use that snapshot for bank balance, configured active allowance, pending activation, authorization and restriction status, lifetime and daily earnings, answer counts, accuracy, completed sessions, and local-day streak. The recent reward list and chart read persisted transaction and session history. Attempts from incomplete sessions contribute to answer counts and accuracy. Before the first recorded answer, accuracy is unavailable. Exact remaining use and screen-time savings are unavailable.

`AppModel.dashboardBankFacts` reads the persisted balance and streak. Proactive practice is enabled for the native service and the engine supplies actual start and resume eligibility, including while apps are accessible or monitoring is paused. The reward duration and question count come from the policy or the resumed session's captured terms. The same service snapshot refreshes after practice actions, authorization and setup changes, and foreground reconciliation.

The last valid answer atomically records one reward keyed by session ID. The completion screen uses that session's durable transaction and matching monitoring generation to distinguish a deposit, a pending allocation, a failed activation with saved credit, and a verified active allowance. A prior allocation can still be shown as saved after its generation ends. Duplicate callbacks and repeated completion requests leave earnings unchanged.

When the current allowance runs out, the extension records the threshold and applies a temporary shield. Opening Earnly redeems an available chunk without additional practice. Each chunk establishes a new generation for cumulative selected-app use. The bank decreases as credit is reserved and allocated while lifetime earned remains stable. A failed activation preserves the credit. Exhausting the bank returns the student to normal shielding. An unsupported catalog cannot enable a configuration without a full unlock set, and a failed replacement preserves the previous working registration. See the [engine handoff](dashboard-engine-handoff.md) for migration, interruption, and allocation invariants.

## Integrated verification

Runs used Xcode 26.6 (17F113) and the iPhone 17 Pro simulator on iOS 26.5.

| Command | Result |
| --- | --- |
| `CLANG_MODULE_CACHE_PATH=/tmp/earnly-integrated-swift-cache swift test --disable-sandbox --scratch-path /tmp/earnly-integrated-spm-build --cache-path /tmp/earnly-integrated-spm-cache --config-path /tmp/earnly-integrated-spm-config --security-path /tmp/earnly-integrated-spm-security` | 45 passed, zero failed. |
| `xcodebuild -project Earnly.xcodeproj -scheme Earnly -configuration Debug -destination 'platform=iOS Simulator,id=8E7A2799-C901-41A2-BA13-AF48D9D08D40' -parallel-testing-enabled NO -testProductsPath <products> build-for-testing` | Debug app, extensions, and test products built. |
| `xcodebuild -testProductsPath <products> -destination 'platform=iOS Simulator,id=8E7A2799-C901-41A2-BA13-AF48D9D08D40' -parallel-testing-enabled NO -resultBundlePath /tmp/earnly-dashboard-integration-final.xcresult test-without-building` | 98 passed, zero failed or skipped. Includes 47 XCTest unit tests, 45 Swift Testing systems tests, and six UI tests. XcodeBuildMCP supplied additional cache and diagnostics flags. |
| `xcodebuild -project Earnly.xcodeproj -scheme Earnly -configuration Release -destination 'generic/platform=iOS' -derivedDataPath /tmp/earnly-dashboard-integration-release -archivePath /tmp/earnly-dashboard-integration.xcarchive archive` | Signed Release archive succeeded. |
| `CI_XCODEBUILD_ACTION=archive CI_ARCHIVE_PATH=/tmp/earnly-dashboard-integration.xcarchive ci_scripts/ci_post_xcodebuild.sh` | Archive metadata validation passed. Deep signature validation passed with local macOS trust services. |
| `xcodegen dump --type json` and `plutil -lint Earnly.xcodeproj/project.pbxproj` | Resolved spec and canonical project parsed successfully. |

The first Debug build and Release archive reported a SwiftUI button argument order error. The error was corrected before the final runs. Final Debug and Release builds emitted three and four AppIntents metadata-skip warnings respectively. The simulator also logged destination and debugger-version diagnostics during successful test execution. Debug reset, preview, and simulator service markers were absent from the Release app binary.

The integrated regression uses the real persisted systems ledger and native presentation mapper to verify proactive practice, incomplete attempts, duplicate grants, a deposit, pending and failed activation, and verified release after reopening the store. The retained systems regressions exercise repeated generations, cumulative selected-use simulation, bank exhaustion, eligibility, lost registration, migration, and selection rollback. The UI suite exercises onboarding, restriction and practice rendering, resume, retry and Debug reset. These results establish deterministic and simulator behavior.

## Physical iPhone procedure

Apple's on-device Screen Time delivery and restriction behavior still need the following signed-device pass. Host foreground redemption is the supported path. The extension-only transition remains unverified.

1. In the canonical project, select the `Earnly` scheme and your physical iPhone as the run destination. Run in Debug using existing signing. Choose SAT in **Settings → Exams** and grant **Settings → Screen Time access**. In **Settings → Allowance**, select one minute for the initial threshold. If a later signed integration includes a native Rapid Testing Mode, repeat with that mode. This revision includes simulator fixtures through Earnly Demo and a native Debug reset, with the regular reward policy on-device.
2. In **Settings → Selected apps**, choose YouTube and one other entertainment app. Check **Today** shows an active one-minute allowance. Open Earnly before exhausting it, complete two **Practice & earn** sessions, and confirm each produces one matching deposit and the reported bank reaches twenty minutes under the standard policy.
3. Use both selected apps until their combined use crosses the initial threshold. Insert unselected-app or locked-device time to verify that it does not use the allowance. Check the shield directs you to Earnly to use banked time.
4. Open Earnly and verify that it activates one ten-minute chunk without requiring questions. Compare the bank, current allowance, and lifetime earnings before and after. Verify that usage starts fresh and that closing Earnly partway through does not reset the generation.
5. Exhaust the first earned chunk and open Earnly to redeem the second. Confirm the bank is zero, lifetime earned remains twenty minutes, and the final earned chunk is monitored. After exhausting it, reopen Earnly and verify the shield remains with no bank balance.
6. Complete a valid practice session while restricted and verify the new registration unlocks the selected apps once. Force-quit and reopen Earnly to check the bank, reward history, statistics, and restriction state. Repeat with a device restart, allowance boundary, selection change, and authorization interruption. Record device, OS, build, observed use and threshold, and shield/reopen behavior. Use **Settings → Monitoring → Turn off restrictions** for recovery if needed.

## Worktree consolidation

The temporary frontend worktree was removed after both feature commits were integrated and published. Its untracked `Earnly 2.xcodeproj` was a byte-for-byte copy of the four corresponding base files. It was checkpointed in `c553734413dd9a3eb5a0d46f6c38e7ff901604bf` before removal. Finder metadata was backed up separately. The systems checkout was an independent temporary clone with the engine commit already verified on GitHub, no unique commits or untracked files, and an ignored SwiftPM build directory. That clone was removed. The repository's main and older archived worktrees remain in place, including the staged change in the older frontend archive.

## Final confirmations

| Question | Result |
| --- | --- |
| Does the original integration project contain the entire app, with one authoritative Xcode project? | Yes. |
| Does the dashboard use production data? | Yes. The native service supplies the actual ledger, practice and monitoring snapshot. |
| Can students earn before restriction, and do bank balances and historical earnings persist? | Yes, verified with persisted-state and integrated projection tests. |
| Can available credit be redeemed, and do earned allowances keep monitoring? | Yes in deterministic tests. Reopening Earnly activates banked time. Device confirmation remains pending. |
| Was existing Apple Screen Time functionality preserved? | Yes in the source, lifecycle regression suite, signed package and extension checks. Real iPhone behavior remains pending. |
| Was the integrated implementation pushed to GitHub? | Yes. The remote was verified at the implementation commit before the report follow-up. |
