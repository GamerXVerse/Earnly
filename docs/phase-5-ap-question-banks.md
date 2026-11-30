# Earnly Phase 5 AP question banks

**NO-GO for production activation.** The branch contains seven offline-compatible development banks with 455 original multiple-choice questions. The remaining 1,445 questions, independent educator review and app integration are open. Every assessed unit has coverage. The current counts do not represent comprehensive coverage of all objectives or official exam weightings.

| AP subject | Validated | Target | Remaining | Questions by unit or period, in order |
| --- | ---: | ---: | ---: | --- |
| Calculus AB | 66 | 300 | 234 | 10 / 8 / 7 / 8 / 9 / 9 / 7 / 8 |
| Precalculus | 54 | 250 | 196 | 18 / 18 / 18 |
| Computer Science A | 50 | 300 | 250 | 11 / 14 / 9 / 16 |
| Biology | 49 | 250 | 201 | 6 / 6 / 6 / 6 / 6 / 6 / 6 / 7 |
| Physics 1 | 80 | 250 | 170 | 10 per unit across 8 units |
| Chemistry | 72 | 250 | 178 | 8 per unit across 9 units |
| United States History | 84 | 300 | 216 | 6 / 6 / 10 / 10 / 10 / 10 / 10 / 14 / 8 |
| **Total** | **455** | **1,900** | **1,445** | |

The difficulty mix is 93 introductory (20.4%), 219 intermediate (48.1%), and 143 advanced (31.4%). These are editorial estimates. Each item has an exam-scoped identifier, version, topic, practice skill, instructional objective and answer rationale. Calculator designations describe practice conditions. Calculator-required coverage remains thin, including in both math banks.

## Curriculum and evidence

- Calculus AB follows the eight AB units in the combined College Board framework. The bank covers analytic, tabular, contextual and graphical interpretation. The scope review removed BC-only Euler and logistic-growth exercises before the final bank. [Calculus AB and BC Course and Exam Description](https://apcentral.collegeboard.org/media/pdf/ap-calculus-ab-and-bc-course-and-exam-description.pdf)
- Precalculus covers polynomial and rational, exponential and logarithmic, and trigonometric and polar functions. Unit 4 is optional course material and outside the exam bank. [Precalculus Course and Exam Description](https://apcentral.collegeboard.org/courses/ap-precalculus)
- Computer Science A uses the Fall 2025 four-unit framework. The items cover primitives, strings, objects, control flow, class creation, arrays, ArrayLists, two-dimensional arrays, sorting and searching. [Computer Science A Course and Exam Description](https://apcentral.collegeboard.org/media/pdf/ap-computer-science-a-course-and-exam-description.pdf)
- Biology follows the eight Fall 2025 units from chemistry of life through ecology. Biology questions use hypothetical examples, model data, and standard biological mechanisms. [Biology Course and Exam Description](https://apcentral.collegeboard.org/media/pdf/ap-biology-course-and-exam-description.pdf)
- Physics 1 follows the Fall 2024 algebra-based framework, including rotation, oscillations and fluids. [Physics 1 Course and Exam Description](https://apcentral.collegeboard.org/media/pdf/ap-physics-1-course-and-exam-description.pdf)
- Chemistry covers the nine Fall 2024 units, from atomic structure through electrochemistry. The bank includes stoichiometry, kinetic laws, thermochemistry, equilibrium and acid–base problems. [Chemistry Course and Exam Description](https://apcentral.collegeboard.org/media/pdf/ap-chemistry-course-and-exam-description.pdf)
- United States History follows the Fall 2026 nine-period framework. Its 42 stimuli are original summaries, each with an archival or institutional source. Per-item source URLs document the factual basis for the questions. [United States History Course and Exam Description](https://apcentral.collegeboard.org/media/pdf/ap-us-history-course-and-exam-description.pdf)

## Verification

- The 140 exact-rational proofs are evaluated by Earnly's existing Swift arithmetic verifier. A separate Python Fraction pass rechecked the proofs and equivalent alternatives. Another derivation independently solved 18 Calculus answer keys from polynomial coefficients. These checks establish exact results for the recorded proofs. Qualitative mathematics, notation, modeling assumptions, chemistry balances and conceptual science also received editorial review.
- A Temurin JDK 21 harness compiled all 50 Java snippets using the Java 17 language and API baseline. It ran 47 programs and compared the actual output against the keyed choice. For the remaining three, it checked specific compiler diagnostics for narrowing conversion, scope and private access.
- The other 265 questions received AI editorial review for support and ambiguity. No item has independent human educator sign-off. Additional educator review should challenge the keyed answers, distractors, pacing, difficulty, curriculum balance and scientific or historical interpretation.
- The assembled bank passed the unchanged Swift loader and 82% near-duplicate threshold, including comparison against existing SAT, PSAT and ACT. No rejected items are in the final set. Draft corrections include clarification of the autosomal segregation assumption and removal or replacement of calculus material outside the AB scope.
- The Swift probe used the existing practice engine and persisted each subject to its own local file. It restored an incomplete session, graded ten responses, verified a 600-second bank deposit and subject-scoped progress, and started a second nonrepeating set. No Groq generation plan was created for the AP profiles. The 64 unchanged Swift package regressions passed.

See the [AP validation report](ap-bank-validation.json) for per-unit, difficulty, verification and calculator counts. Reproduce the run from the AP worktree with Python 3, Swift 6 and a JDK supporting `--release 17`.

```sh
python3 tools/ap/validate.py --java-home /path/to/jdk/Contents/Home
```

Use `--write-report` when deliberately updating the checked-in fragment and report. The tool creates and removes its temporary assembly under the AP worktree's ignored `.build` directory. The AP directory is outside SwiftPM's active app resources.

## Integration after content approval

1. Start from the completed exam-bank expansion branch. Add the seven subject files to `Earnly/ExamBanks`, projecting each shard to its `version`, `questions`, `passages`, and `exhibits`. Merge only the seven `ap:` entries from `content/ap/curriculum-ap.json` into the latest main manifest. Resolve collisions by preserving published IDs.
2. Use `ExamType.ap(subjectCode:)` as the history, selection and progress key. The existing engine already scopes histories by exam. Unit, instructional objective, and skill are available on question snapshots. Before exposing unit- or objective-specific practice, group progress and remediation by these fields within the subject and test selection against full reward-session requirements.
3. Add reviewed AP subjects to native profile mapping and onboarding/settings only after each meets the release criteria. Preserve source attributions and calculator expectations in the app presentation. The existing decoder ignores the AP-only calculator, source and Java proof fields, so their visible presentation requires an integration change. Java examples were validated as textual passages. Monospaced code presentation and small-screen inspection still need device UI verification.
4. Regenerate the shared validation report against the latest combined bank, then run the AP probe, Swift and Xcode regressions, and the existing signed Release checks. The prototype is this temporary assembly only. This branch changes no shared loader, adaptive component, CI workflow, Xcode project or production configuration.

Physical Screen Time and live Groq remain separate release gates. No AP subject was activated and no TestFlight build was uploaded.
