# Xcode Cloud CI regression fix

## Root cause

In Build 13 for `bf8e4f3`, preflight, the Release archive, and all three export steps passed. The post-build script failed because it required an `application-identifier` entitlement in the intermediate `CI_ARCHIVE_PATH` product. Xcode Cloud 27.2 archived with `CODE_SIGN_IDENTITY=-`. The downloaded archive has valid ad hoc signatures and the correct code identifiers but lacks provisioning identifiers. The separately signed App Store export has those identifiers. [Build 13 archive logs](https://appstoreconnect.apple.com/teams/21e440c4-4974-4659-8e6c-424d17f981b4/xcode-cloud/products/2497BCFB-02D6-452F-8260-5DEA3416A769/builds/f7e07db6-593a-4e4f-b001-d23edca983a4/action/e2f12113-9a0f-494d-bc47-179a8022877c/logs)

The archive and the App Store export both embed `https://earnly-integration.vercel.app`. The exported app is signed with production App Attest, Family Controls, and the expected App Group. Its provisioning profile permits production App Attest. All three exported extensions have their original bundle identifiers and Family Controls entitlements. The monitor and shield configuration share the App Group. The shield action has no App Group. The export uses Xcode Cloud's build number 13, while the intermediate archive uses the project's build number 1.

## Correction

`ci_scripts/ci_post_xcodebuild.sh` verifies the signature, code identifier, capabilities, metadata, and credential exclusion for each archived bundle. It accepts an absent provisioning identifier only on a verified ad hoc intermediate archive in Xcode Cloud. Cloud runs must additionally validate the App Store export from `CI_APP_STORE_SIGNED_APP_PATH`. That pass verifies Apple-anchored signatures, provisioning identifiers, consistent signing-team entitlements, disabled debugging, production App Attest, and export version metadata. It uses `CI_BUILD_NUMBER` for the exported build number and retains the archive's marketing version. The signed distribution output undergoes the same URL, extension, and credential checks. [Xcode Cloud archive environment variables](https://developer.apple.com/documentation/xcode/environment-variable-reference)

The pre-build script, entitlement files, canonical Xcode project, and matching XcodeGen specification required no edits.

## Verification

| Check | Result |
| --- | --- |
| Original validator on the exact Build 13 archive | Reproduced the missing provisioning identifier failure |
| Updated validator on Build 13 archive and signed export | Passed using the recorded Cloud environment semantics |
| Updated validator on a local Xcode 26.6 development-signed Release archive | Passed |
| Export identity and metadata rejection | Missing exports, ad hoc substitutes, and an incorrect Cloud build number were rejected |
| Local Release preflight | Passed |
| Swift package, Xcode simulator, backend | 58, 111, and 7 tests passed, respectively. TypeScript type checking passed. |

The local machine uses Xcode 26.6 and a development signature. The downloaded Build 13 artifacts cover the Cloud archive and distribution signatures directly. The replacement workflow's status is recorded on [GitHub](https://github.com/GamerXVerse/Earnly/commits/integration/phase-2). The Default workflow uses Distribution Preparation **None** and has no post-actions.
