# Earnly SAT practice and Groq personalization

## Practice and question bank

Earnly's existing practice engine selects and commits a complete question set before showing a question. The engine validates that the bundled bank can supply the full configured session before configuration succeeds. A network request is never part of starting, resuming, submitting, finishing, or crediting that session. The existing Screen Time journal, restriction recovery, and reward ledger continue to own their respective state.

| Digital SAT domain | Introductory | Intermediate | Advanced | Total |
| --- | ---: | ---: | ---: | ---: |
| Information and Ideas | 8 | 8 | 8 | 24 |
| Craft and Structure | 8 | 8 | 8 | 24 |
| Expression of Ideas | 8 | 8 | 8 | 24 |
| Standard English Conventions | 8 | 8 | 8 | 24 |
| Algebra | 9 | 9 | 9 | 27 |
| Advanced Math | 9 | 9 | 9 | 27 |
| Problem-Solving and Data Analysis | 9 | 9 | 9 | 27 |
| Geometry and Trigonometry | 9 | 9 | 9 | 27 |
| **Total** | **68** | **68** | **68** | **204** |

The app bundles 96 original Reading and Writing items and 108 distinct parameterized Math items across 13 problem families. The Reading and Writing items have original passages, editorial answer keys and rationales, and structural checks for intact passages and four distinct options. Their editorial review considered each distractor against the passage or sentence. The Math items have independently checked calculations and explanations. Automated tests enumerate all bundled items and every admissible pair of generated operands. Each item carries a stable identifier, exam, section, domain, skill, difficulty, stem, four answers, key, explanation, and provenance. The catalog follows the published domain and skill descriptions. [College Board assessment framework](https://satsuite.collegeboard.org/media/pdf/assessment-framework-for-digital-sat-suite.pdf)

The Math renderer owns the wording, notation, choices, answer key, and explanation. Groq proposes integers for allowlisted templates using strict structured output. The backend rejects unexpected fields, tasks, cardinality, ranges, and malformed or truncated output. iOS repeats the operand, recipe, and item checks. It screens incoming items against cached and previously assigned stems and serves an eligible cached item at most once. This constrains ambiguity and eliminates provider-authored distractors, explanations, expressions, and passages. The app labels these items as unofficial AI-generated SAT-style practice.

## Personalization and local data

Attempts remain in the existing atomic local state file and join to the exact question snapshot for exam, domain, skill, difficulty, and provenance. New attempts include elapsed time from presentation or resume to submission. Previous exposure is derived from earlier assigned sessions. Older attempts decode without response times, and older questions retain their original answer keys and feedback. Progress shows correct and attempted counts by domain and skill.

Selection favors unseen items, then least recently assigned items. It estimates weakness from up to 12 recent attempts per skill and domain using a two-correct, two-incorrect prior. Recent skill misses add weight, while repeated domains and skills incur an in-session penalty. Difficulty can move up or down after at least four relevant attempts, and an explicit difficulty preference takes precedence when ranking comparable items. These are practice levels with no calibrated score relationship.

The app prefetches at practice entry or session completion, plus when consent is granted. It requests at most three Math recipe targets from distinct domains. A target identifies a skill and its practice difficulty. Raw attempts, scores, exposure IDs, timestamps, student information, and Screen Time data stay on device. The request to Groq contains only those recipe codes and a server-generated variation seed. The App Attest key identifier and proof are visible to Earnly's backend for authorization and stay outside the provider request. The local candidate cache is bounded to nine entries, with at most roughly a third of a standard set filled by cached AI questions. Removing consent cancels prefetch and clears unassigned candidates. An in-progress session keeps its committed question snapshot.

## Deploy the optional online feature

1. Create a Vercel project for this repository and select `backend` as the root directory, the Other framework preset, and Node.js 24. The project uses plain Vercel Functions and the committed npm lockfile. Use a separate Vercel project and Redis database for staging. [Vercel Node.js runtime](https://vercel.com/docs/functions/runtimes/node-js)
2. Provision an Upstash Redis REST database. The free tier can support low-traffic pilots subject to its limits. Keep production and development state separate and key eviction disabled to preserve replay and quota guarantees. [Upstash Redis pricing](https://upstash.com/pricing/redis)
3. Configure the server-side variables below, then deploy. The public API paths are `POST /api/attest/challenge`, `POST /api/attest/enroll`, and `POST /api/questions/generate`.
4. Enable App Attest for the host App ID and refresh its provisioning profile. Release builds use the tracked production backend URL and production App Attest entitlements. The Screen Time extensions retain their existing entitlements. Use a physical iPhone for a signed end-to-end check. See [production backend verification](production-backend-verification.md). [Apple App Attest](https://developer.apple.com/documentation/devicecheck/establishing-your-app-s-integrity)

| Server variable | Value |
| --- | --- |
| `GROQ_API_KEY` | GroqCloud API key. Store as a server secret. |
| `GROQ_MODEL` | Optional. Default `openai/gpt-oss-120b`. Overrides must support Groq strict JSON schema output. |
| `EARNLY_APPLE_TEAM_ID` | Apple Developer Team ID used to verify App Attest. |
| `EARNLY_BUNDLE_ID` | Host bundle ID. The current project uses `com.earnly-testing-secure.app`. |
| `UPSTASH_REDIS_REST_URL` | HTTPS URL for the database. |
| `UPSTASH_REDIS_REST_TOKEN` | Redis REST write token. Store as a server secret. |
| `EARNLY_RATE_LIMIT_SALT` | Random secret of at least 32 characters for hashing ingress IP addresses. |
| `EARNLY_APP_ATTEST_DEVELOPMENT` | Optional. Set to `1` for a dedicated non-production deployment that accepts development attestation. |

For a local Debug build against staging, the ignored `Config/Signing.local.xcconfig` can contain these settings. Use the real deployment hostname.

```xcconfig
EARNLY_HOST_ENTITLEMENTS = Config/Earnly.entitlements
EARNLY_PRACTICE_BACKEND_URL = https:/$()/practice.example.com
```

The iOS build contains the configured public backend URL. App Attest keys are generated on device. The Groq secret belongs only in the Vercel environment. Debug builds without an endpoint remain fully offline. The default model was listed in Groq's current model catalog and supports strict structured outputs. Requests go to the GroqCloud OpenAI-compatible `https://api.groq.com/openai/v1` base. [Groq supported models](https://console.groq.com/docs/models) · [Groq structured outputs](https://console.groq.com/docs/structured-outputs)

## Security, caching, and costs

Challenges are random, single-use, key- and operation-bound, and expire after two minutes. Enrollment verifies Apple's attestation and the application's identity. Generation verifies the assertion over the exact submitted bytes. A Redis transaction checks and updates the assertion counter, consumes the challenge, and reserves quota across concurrent Function instances. Redis failures close the inference path and leave offline practice available.

Ingress quotas are 24 requests per IP per minute, 120 globally per minute, and 3,000 globally per UTC day. Inference is limited to one batch per attested key per 90 seconds, four per key per UTC day, and 500 globally per UTC day. Redis enrollment expires after 90 days without an authenticated request. Each inference gets a seven-second total provider window and a 768-token completion cap. Upstream 502, 503, and 504 responses can trigger one retry within that same window. Both provider and service quotas return HTTP 429 with `Retry-After`. HTTP responses use `no-store` because the device caches validated candidates for future sessions and generation is intended to vary by request.

At the listed default-model rates of $0.15 per million input tokens and $0.60 per million output tokens, 500 input tokens and the full 768-token completion cost about $0.00054 per provider call, or $0.54 per 1,000 calls. With one billable retry on every request, the estimate doubles to about $1.07 per 1,000 accepted batches. The 500-batch global limit corresponds to about $0.54/day under that retry and token assumption. Vercel and Redis costs are separate. [Groq model pricing](https://console.groq.com/docs/model/openai/gpt-oss-120b)

## Privacy and production limits

The feature defaults to off. The Practice screen identifies Groq and asks users to affirm that they are at least 18 and consent before transferring learning-derived tags. The Groq agreement sets an 18+ access requirement and defines downstream users of a customer application. Confirm applicability with Groq and obtain any required permission before enabling online practice for a broader audience. The in-app confirmation is a self-report. Keep offline practice available to minors and institutions whose requirements have yet to be addressed. [Groq Services Agreement](https://console.groq.com/docs/legal/services-agreement)

Before public rollout, verify Groq organization data controls, enable Zero Data Retention where appropriate, and review the DPA, regional transfers, Vercel and Upstash logs and retention, the privacy policy, and App Store privacy disclosures. Groq documents that inference inputs and outputs can be temporarily retained for reliability or abuse investigations unless Zero Data Retention applies. Review age-related and school privacy obligations for the intended audience and jurisdictions. [Groq data handling](https://console.groq.com/docs/your-data) · [Groq Data Processing Addendum](https://console.groq.com/docs/legal/customer-data-processing-addendum) · [App Store Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)

The offline Math count includes variants of shared families. Difficulty labels are editorial, and the bank has yet to receive external educator or psychometric review. New AI output is limited to Math template parameters. Staging verification still requires an actual Vercel/Redis deployment, a Groq key authorized for testing, and a provisioned physical device for Apple's attestation and real Screen Time exercises.

## Verification

The Swift package regression suite covers catalog coverage and schema, exhaustive Math keys, selection and prior exposure, answer timing, consent revocation, generated-candidate deduplication, upgrade compatibility, offline completion, proactive earning, and persistent banking across restriction cycles. The Xcode suite runs host and UI tests. The TypeScript suite exercises the generation handler with mocked Groq and attestation dependencies, covering strict output, retry bounds, service and upstream quotas, input rejection, invalid output, and replay denial. The archive check scans the app and all embedded Screen Time extensions for Groq credential markers.

| Check | Result |
| --- | --- |
| Swift package | 58 tests passed. |
| Xcode Debug on iPhone 17 Pro simulator | 111 tests passed, including 6 UI tests. |
| iOS Release | Unsigned device archive succeeded. The app and all three extensions passed metadata and credential scanning. A temporary archive copy with an injected dummy credential marker was rejected. The build expanded the configured public backend URL. |
| TypeScript backend | Type check and 6 mocked endpoint tests passed. |

This table records the initial implementation checks. See [production backend verification](production-backend-verification.md) for the deployed service and signed release checks.
