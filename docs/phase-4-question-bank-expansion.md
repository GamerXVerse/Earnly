# Earnly Phase 4 question bank expansion

**NO-GO for integration as the completed Phase 4 bank.** The feature supports complete offline SAT, PSAT/NMSQT, and ACT reward sessions. The validated catalog contains 375 questions, 1,625 below the target. New items still need independent educator review before release.

## Coverage

| Exam or section | Items | Target | Remaining |
| --- | ---: | ---: | ---: |
| SAT Reading and Writing | 112 | 600 | 488 |
| SAT Math | 134 | 600 | 466 |
| **SAT** | **246** | **1,200** | **954** |
| PSAT/NMSQT Reading and Writing | 17 | 200 | 183 |
| PSAT/NMSQT Math | 43 | 200 | 157 |
| **PSAT/NMSQT** | **60** | **400** | **340** |
| ACT English | 15 | 100 | 85 |
| ACT Mathematics | 29 | 100 | 71 |
| ACT Reading | 12 | 100 | 88 |
| ACT Science | 13 | 100 | 87 |
| **ACT** | **69** | **400** | **331** |
| **Total** | **375** | **2,000** | **1,625** |

Each of the four SAT Reading and Writing domains has 28 items. SAT Math has 34 in Algebra, 33 in Advanced Math, 34 in Problem-Solving and Data Analysis, and 33 in Geometry and Trigonometry. PSAT/NMSQT materials use a separate problem set with shorter passages, more direct inference, concrete linear models, and geometry within the PSAT/NMSQT framework. ACT covers the current core sections and the optional Science section. ACT Science appears in general ACT practice sets. Practice uses four-option multiple choice and short practice sets. It does not reproduce official pacing, adaptive modules, full ACT passage lengths, free-response entry, section selection, or exam scores. [College Board SAT Suite domains and skills](https://satsuite.collegeboard.org/practice/content-domains) · [College Board SAT Suite math specifications](https://satsuite.collegeboard.org/k12-educators/about/alignment/math) · [Official PSAT/NMSQT Student Guide](https://satsuite.collegeboard.org/media/pdf/psat-nmsqt-student-guide.pdf) · [Enhanced ACT reporting categories](https://www.act.org/content/act/en/products-and-services/the-act-educator/the-act-test/enhancements-k12/faqs.html) · [ACT exam sections](https://www.act.org/content/act/en/products-and-services/the-act/test-preparation/act-exam-sections-and-structure.html)

The difficulty distribution is 104 introductory (27.7%), 150 intermediate (40.0%), and 121 advanced (32.3%). Introductory items address direct comprehension or one-step application. Intermediate and advanced items add reasoning steps, closer distractors, synthesis, or model comparison. These design estimates have no empirical score calibration.

## Architecture and persistence

`Earnly/ExamBanks/curriculum.json` maps exam skill codes to sections and domains. Each exam resource declares a content version, questions, reusable passages, and accessible table or bar-chart exhibits. The loader validates questions and resolves references before they enter the active pool. Selected items persist their stem, options, key, explanation, passage and exhibit in the existing atomic local session store. Version and provenance for new resources travel with the question. Legacy SAT metadata and original IDs remain readable. Questions and grades in saved sessions stay tied to their original snapshots.

The production system selects from the bundled catalog. Multi-exam profiles rotate by least recently assigned exam, with deterministic ties. Each new session draws from a single exam and a separate local history. A smoothed accuracy estimate combines domain and skill performance, with extra weight for recent misses. The selector favors unseen items, then least recently presented items. Domain, skill, and repeated-passage penalties preserve variety. Recent performance adjusts the target difficulty unless the student set a preference. Scores and history remain on-device. Progress reports results by exam, section, domain and skill.

The standard reward rule still requires 10 questions. Preflight verifies that each selected active bank can supply the full set before monitoring starts or an active profile changes. Existing AP-only preferences are preserved and get SAT practice as an offline recovery path. New AP-only choices are unavailable. Prior practice attempts, banked time, and ongoing restrictions continue using the original storage and lifecycle rules. No database schema bump is required.

Groq remains SAT-only and adults-only. Existing App Attest, Redis rate limiting, provider calls and operand validation continue to use their existing paths. Cache assignment is scoped to SAT and consent revocation still discards unassigned candidates. Live Groq remains a separate release gate. [Production personalization audit](ai-personalization-production-audit.md)

## Content authoring and separate verification

The 375 items include 208 eligible existing questions and 167 new ones. The existing contribution includes 108 SAT items produced by 13 established template families. Counting each of those legacy families once gives a more conservative content breadth of 280. No new numeric variants were added solely to meet a quota. Six new problem families supply one seeded exemplar each. Their IDs, parameters and distractor order can be regenerated with `python3 tools/seeded_exam_math.py`. Use `--check` to confirm a clean checkout matches the approved exemplars.

- **206 mathematically checked items.** The independent Swift evaluator checks the new and imported Math keys using bounded exact rationals. It checks choices for algebraic equivalence within the supported numeric representation, rejects undefined division, and verifies supplied unit suffixes. Original SAT template regression tests independently solve every bundled operand and every admissible Groq operand pair. The structured proofs test the arithmetic and keys. Reviewers still need to confirm that each proof encodes the words, that the difficulty is appropriate, and that distractors represent plausible misconceptions.
- **169 editorial items.** This includes 96 prior SAT Reading and Writing items and 73 new or carried-forward literacy and science items. A separate AI pass checked answer support against each passage or exhibit, grammatical alternatives, the direction of transitions, and limits of scientific inference. The new science material uses fictional classroom experiments and self-contained data. No question has independent human educator sign-off.
- **0 exact duplicates or unexpected near duplicates in the passing catalog.** The validator found 308 highly similar pairs within established SAT math families. It reports those separately. It compares normalized prompts and context with number-normalized word trigrams and an 82% similarity threshold. This catches many near copies and common numeric substitutions. Paraphrases and very short prompts still require editorial review. The broken-key, broken-exhibit and duplicate fixtures deliberately fail validation. No item failed the final candidate report.

Run the reproducible gate from the repository root.

```sh
python3 tools/seeded_exam_math.py --check
swift run -c release ValidateQuestionBank > /tmp/earnly-content-report.json
diff -u docs/exam-bank-validation.json /tmp/earnly-content-report.json
swift test
```

The [machine-readable validation report](exam-bank-validation.json) records the counts by exam, section, domain, skill, difficulty, and review status. The GitHub Actions workflow reruns the generator check, validator and package suite. The committed project and XcodeGen spec both use the existing local Swift package for the bank. The Release archive and App Store export validation from `02266e3` remains in the Xcode Cloud scripts.

## Verification and performance

| Check | Result |
| --- | --- |
| Swift package | 64 tests passed, including exam isolation, differentiated weakness and difficulty, content rejection, oversized-policy refusal, rotation, snapshot restore, banking and consent revocation. |
| Xcode simulator | 119 tests passed, including 8 UI tests. The suite exercises passage and chart rendering from the bundled resource and an application launch measurement. Screen Time and practice integration exercised simulator or test adapters. Real-device Screen Time is a separate gate. |
| Backend | TypeScript type check and 7 tests passed. No backend files changed. |
| Signed Release archive | Existing preflight and post-archive scripts passed. The host URL, production App Attest, Family Controls, app groups, extension metadata, signatures and credential exclusion were verified. The local archive uses Apple Development signing. |
| Catalog cold load | Median 12.6 ms, range 12.3–14.0 ms in five separate optimized arm64 macOS processes. Timing includes JSON decode, item validation and indexing, with the report similarity scan measured outside the load window. |
| App launch | Debug simulator mean 0.809 s across five launches using XCTest's application launch metric on iPhone 17 Pro / iOS 26.5. The demo launch measures the app shell. The standalone load timing covers the bank. |
| Signed application size | 5,417,967 bytes (5.17 MiB) on Release, compared with 4,495,477 bytes (4.29 MiB) for the signed baseline. The current SwiftPM layout embeds a 137,720-byte copy of the JSON in the host and in each of the two extensions that link the package. |

## Adding AP banks

Assign subject codes `calculus-ab`, `precalculus`, `computer-science-a`, `biology`, `physics-1`, `chemistry`, and `us-history`. For each subject, start with its official Course and Exam Description. Define the section, domain, stable unit, learning objective, and skill codes in the manifest under `ap:<code>`, with the item resource named `ap-<code>.json`. Assign stable IDs once and increment the bank version for substantive content edits. Add subject-specific mathematical verification and any required new stimulus or response format before authoring items that depend on it. Current presentation supports text, passages, tables and bar charts. Symbolic input, coding tasks, diagrams, lab free response and document-based rubrics require their own presentation and grading contracts.

Run the strict validator and assemble complete offline sets before exposing a subject in onboarding or settings. Add session and grading tests for that subject, verify the legacy AP recovery path, and get independent review of every new answer key and curriculum mapping. No AP items were added. [College Board AP course and exam descriptions](https://apcentral.collegeboard.org/courses)

The feature branch is isolated from `integration/phase-2`. No TestFlight build was uploaded.
