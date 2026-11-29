# Earnly AI personalization production audit

November 29, 2026 · `GamerXVerse/Earnly` · `integration/phase-2`

**NO-GO for the next TestFlight release with Groq personalization as a verified feature.** The optional flow remains adults-only. A successful production inference from an eligible tester's physical iPhone and confirmation that the result reached a subsequent practice set are release gates. The teen-facing product can continue to use the bundled adaptive practice path.

## Provider eligibility

The June 22, 2026 Groq Services Agreement sets a minimum age of 18 for accessing or using GroqCloud in §2. Section 1 defines both authorized account users and downstream end users as Authorized Users. Sections 3.1–3.2 describe downstream access through a customer application and make the customer responsible for those users' compliance. The published terms therefore clearly cover individual account access, and their structure supports applying the minimum to Earnly's downstream inference users. Section 6.3 assigns customers responsibility for laws governing apps directed at or likely to be accessed by minors. It contains no express exception to §2. No applicable negotiated terms or written authorization for Earnly's 16–17-year-olds were available for review. Retain the adult self-attestation and seek written clarification covering this specific server-mediated flow before enabling it for minors. [Groq Services Agreement](https://console.groq.com/docs/legal/services-agreement) · [Current Groq policies and notices](https://console.groq.com/docs/legal) · [Groq Acceptable Use and Responsible AI Policy](https://console.groq.com/docs/legal/ai-policy)

Groq's privacy policy says its services are not directed to children and describes its handling of identifiable information from people under 18. GroqCloud separately documents that it always retains usage metadata, ordinarily does not retain inference content, and may retain inputs and outputs for service reliability or abuse investigations unless eligible data controls prevent it. Earnly's actual organization settings and any negotiated DPA remain unverified. [Groq privacy policy](https://groq.com/privacy-policy) · [GroqCloud data handling](https://console.groq.com/docs/your-data) · [Groq Data Processing Addendum](https://console.groq.com/docs/legal/customer-data-processing-addendum)

| Alternative | Conditions for use with ages 16–17 |
| --- | --- |
| OpenAI API | Its developer guidance explicitly covers apps serving minors. The Services Agreement requires parent or guardian consent, and the guidance requires age-appropriate output and child-safety measures. The guidance calls for Zero Data Retention before processing personal data from children under 13 or the applicable age of digital consent. Confirm applicable law, endpoint eligibility and retention before selecting the provider. [Services Agreement, §3.3](https://openai.com/policies/services-agreement/) · [Under-18 guidance](https://developers.openai.com/api/docs/guides/safety-checks/under-18-api-guidance) |
| Anthropic API | Commercial terms authorize customer applications. The organizations-serving-minors guidelines explicitly cover downstream users, require AI disclosures and describe safeguards such as age verification, moderation and monitoring. Evaluate the requirements and account terms for the chosen model. [Commercial terms](https://www.anthropic.com/legal/commercial-terms) · [Organizations serving minors](https://support.claude.com/en/articles/9307344-responsible-use-of-anthropic-s-models-guidelines-for-organizations-serving-minors) |

## Production and local evidence

| Pipeline boundary | Result |
| --- | --- |
| Production deployment | The Vercel production alias served the Ready Git deployment for baseline `02266e3` at the start of the audit. The three POST endpoints returned their expected Earnly HTTP 400 validation errors for empty JSON. [Baseline deployment](https://vercel.com/gamerxverses-projects/earnly-integration/DHQaimQ6ZdJvN6CTRD6J3Nuu9Jf4) |
| Production challenge and Redis | A synthetic key identifier got HTTP 200 and a 64-character hex enrollment challenge, then HTTP 404 `enrollment_required` on a generation challenge. These responses exercised the Redis ingress counter, nonce write and key lookup. Quota enforcement at the production limit was left to the authenticated device check and automated error-path coverage. |
| Physical iPhone enrollment, assertion, and inference | A paired iPhone was detected. A fresh enrollment and a successful attested generation request require an isolated QA installation and an eligible adult who opts in. No complete live chain had been established when the HTTP probes ran. |
| Deterministic math validation | Swift independently checks the expected answer for every supported operand pair. Backend fixtures reject invalid ranges, repeated and off-topic recipes, malformed or truncated provider output and excessive payloads. |
| Candidate cache and assignment | The Swift suite injects candidate fixtures, checks validation and deduplication, reloads the store, assigns generated candidates in a later set, and verifies offline sessions after revocation. These fixtures establish local behavior. |
| Academic differentiation | Separate synthetic local histories with repeated nonlinear-equation and geometry-similarity misses prioritize `.quadratic` and `.similarity`, respectively. Each test set includes a fixture carrying the matching generated provenance. Groq chooses operands for on-device recipe targets. Live differentiation across physical installations still requires two fresh, separately opted-in profiles. |

## Fixes and privacy verification

- Prefetch now waits while consent is being written. Revocation cancels the existing task, and the store uses a consent generation UUID to reject a stale response even across a revoke-and-reenable cycle. The local transaction clears unassigned candidates. Assigned session snapshots remain available for completion and grading.
- Practice and Settings now describe the recipe-level data transfer, the purpose of App Attest and hashed-IP rate limiting, and the effect of turning off consent. The Practice dialog retains explicit adult opt-in and offers an offline choice. The full Earnly privacy policy URL and App Store Connect privacy declarations still need release-owner verification. [Apple App Review Guidelines, §5.1](https://developer.apple.com/app-store/review/guidelines/#privacy)
- The client sends recipe codes, an attestation key identifier and cryptographic proof to Earnly's backend. The provider receives recipe codes and a server-generated variation seed. Raw answers, timing, scores, practice history and Screen Time data are absent from both server request formats. The backend stores attestation public keys and counters by installation key, short-lived challenges and quota counters. It has no query for a student's history or prior generated results. Local state and App Attest key references are scoped to the installation in normal use. Backup/restore and transfer behavior remain unverified.
- Backend or App Attest failure leaves practice selection and rewards independent of the network. The host and its extensions contain the public URL and capabilities. Groq and Redis credentials are loaded by the server. The Release validator scans all packaged files for known server credential markers and checks the host and each extension signature and capability.
- The pre-archive and post-archive scripts from `02266e3` are preserved. Xcode Cloud continues to validate the intermediate archive and the separately signed App Store export.

## Physical-device acceptance

1. On a disposable QA installation of the signed Release build, choose SAT and seed synthetic misses with online practice off. Have an eligible adult confirm the consent dialog. Use a fresh installation for proof of enrollment. Preserve any existing installation that contains real history.
2. Record UTC timestamps for `200` enrollment challenge, enrollment, generation challenge and generation from Vercel request records. Correlate the generation request with Groq usage for the same time window. Capture status, request IDs and candidate counts where available. Keep credentials, attestations, nonces, IPs and individual answers out of the audit.
3. Reopen Practice and start a new session. Find the app's AI-generated provenance label and confirm its math topic and answer key. A session already underway keeps its existing questions. Repeat with a separately installed profile and a different weakness. Use a fresh request window and verify provider usage for both runs.
4. On the disposable setup, verify a legitimate request inside the quota window returns `429` with `Retry-After` if it reaches the server. Client cooldown can suppress that request. Disconnect the network after opt-in, then check that a new set completes offline and earns its usual credit. Revoke consent before assignment and verify the next set excludes the discarded batch. Exercise native Screen Time authorization, a real shield, reward release and bank accounting with explicit device permission.

## CI and release status

| Check | Result |
| --- | --- |
| Swift package | 59 passed in 5 suites, including the new synthetic-installation differentiation regression. |
| Xcode 26.6, iPhone 17 Pro simulator, iOS 26.5 | 112 passed, including 6 UI tests. Screen Time UI and accounting used simulated services or state. |
| Backend, Node 24 | Clean locked npm install, TypeScript type check and 7 tests passed. Tests use provider and attestation doubles and load all compiled route entry points. |
| Signed local Release archive | Passed preflight and post-archive checks for the production URL, signed host and extension entitlements, bundle metadata and known credential markers. The local artifact uses Apple Development signing. No TestFlight upload was performed. |

Baseline `02266e3` passed the Xcode Cloud Default workflow including **Archive – iOS**, and the Vercel production deployment check. [Xcode Cloud baseline](https://appstoreconnect.apple.com/teams/21e440c4-4974-4659-8e6c-424d17f981b4/apps/6839490341/ci/builds/4488f504-fab3-434d-b921-7e29ae496cd5) · [Vercel baseline](https://vercel.com/gamerxverses-projects/earnly-integration/DHQaimQ6ZdJvN6CTRD6J3Nuu9Jf4)

Check the status of the corrective commit in the branch history and confirm the Xcode Cloud archive action and Vercel deployment are both successful before release. [Integration branch checks](https://github.com/GamerXVerse/Earnly/commits/integration/phase-2/)
