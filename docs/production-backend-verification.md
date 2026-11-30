# Earnly production backend verification

November 29, 2026

## Release configuration and archive

The canonical Earnly host target tracks `https://earnly-integration.vercel.app` in its Release build settings. Both the committed Xcode project and its XcodeGen specification select `Config/Earnly.entitlements` for Release on iPhone. This sets the host App Attest environment to `production` and keeps Family Controls, the App Group, and the existing bundle ID. The Debug configuration retains its separate development settings. [Apple App Attest environment](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.devicecheck.appattest-environment)

Xcode created a signed Release archive using the team's Apple Development identity and an automatically refreshed provisioning profile for device verification. The archive preflight confirmed the resolved Release settings. The post-archive check rejected a dummy Redis credential marker in a temporary copy and verified the embedded URL, signed identifiers and capabilities, bundle metadata, and exclusion of Groq and Redis credential markers from the app and its embedded extensions. The development-signed Release archive was installed in place and launched on the connected iPhone. Xcode Cloud can use the tracked settings for subsequent distribution-signed archives.

| Signed target | Family Controls | App Group | App Attest |
| --- | --- | --- | --- |
| Earnly | Enabled | `group.com.earnly-testing-secure.app` | Production |
| Device Activity Monitor | Enabled | `group.com.earnly-testing-secure.app` | — |
| Shield Configuration | Enabled | `group.com.earnly-testing-secure.app` | — |
| Shield Action | Enabled | — | — |

## Live backend

The original production deployment built from the repository root and returned Vercel `NOT_FOUND` for the API paths. The Vercel project now builds the `backend` directory on Node.js 24. Once Vercel routed the requests, runtime logs exposed a second issue. Compiled JavaScript still imported `.ts` paths. The server source now uses Node ESM `.js` specifiers and the backend tests exercise the emitted JavaScript, including all three deployed API entry points. The Git deployment from commit `9eac8ba` reached Ready and took the production alias.

| Unauthenticated production request | Observed result |
| --- | --- |
| `GET /api/questions/generate` | `405 method_not_allowed` |
| `POST /api/attest/challenge`, enrollment with a fresh test key identifier | `200` and a correctly formed challenge |
| `POST /api/attest/challenge`, generation with the unregistered identifier | `404 enrollment_required` from Earnly |
| `POST /api/attest/enroll`, empty JSON | `400 invalid_enrollment_request` |
| `POST /api/questions/generate`, empty JSON | `400 invalid_generation_request` |

The public API returned application JSON without redirects or Vercel authentication. Vercel protection settings were preserved. The successful challenge exercised server configuration loading, Redis-backed rate limiting, and a Redis write. The unregistered-key request exercised a Redis lookup and confirmed that key enrollment is required before generation. These probes used synthetic request data and exercised no Groq inference.

## Verification

| Check | Result |
| --- | --- |
| Swift package | 58 tests passed. Coverage includes deterministic question validation, candidate caching and selection, offline completion, and persistent earning and banking across restriction cycles. |
| Xcode Debug on iPhone 17 Pro simulator | 111 tests passed, including 6 UI tests. |
| Backend | Clean npm install and TypeScript type check passed. Seven tests passed, including mocked provider and attestation flows and a compiled route-loading test. |
| Signed iOS Release | Archive, signature checks, and production entitlement checks passed. Installed and launched on the connected iPhone. |

Earnly still starts practice using the offline question bank. At the time of this verification, the app requested adult self-attestation and opt-in before sending any learning-derived topics. See the [implementation guide](groq-personalization-implementation.md#privacy-and-production-limits) for the current consent flow. Rewards and monitoring can proceed independently of the network.

Production App Attest enrollment and live Groq inference require an eligible user to opt in on the iPhone. The install and launch succeeded. An authenticated generation result and its appearance in the device’s practice session are pending confirmation. Simulator and mocked tests do not establish a live provider result.

No TestFlight build was uploaded.
