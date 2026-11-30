# Earnly combined examination release candidate

This branch combines 457 questions from examination expansion commit `7603e45` and 455 questions from AP commit `a849d0c`. No questions were generated for this release. The existing standardized resources and manifest entries match the expansion branch.

| Exam | Bundled questions |
| --- | ---: |
| SAT | 246 |
| PSAT/NMSQT | 99 |
| ACT | 112 |
| AP Calculus AB | 66 |
| AP Precalculus | 54 |
| AP Computer Science A | 50 |
| AP Biology | 49 |
| AP Physics 1 | 80 |
| AP Chemistry | 72 |
| AP U.S. History | 84 |
| **Total** | **912** |

The seven AP units of selection are available in onboarding and Settings. The existing engine rotates selected exams and tracks practice attempts, exposure and accuracy by the full exam identifier, including the AP subject code. Unknown legacy subjects remain saved. An unsupported selection still has access to fallback SAT questions. Earlier session snapshots, attempts and reward balances retain their existing encoding. New AP snapshots include their calculator designation, source URLs and whether a passage contains Java code. Java passages render in horizontally scrollable monospaced text, and math notation is preserved verbatim in the resources.

The unchanged similarity threshold found zero exact or unexpected near-duplicates. The active-bundle probe compares the shipped AP assets to the original shards, checks Java outputs and compiler errors, and verifies a ten-question start, restoration, grading, ten-minute balance credit and a nonrepeating follow-up for all ten exams. The AP item pool passed development validation. Independent educator review, live Groq and physical-device Screen Time are separate release gates.

The signed local Release archive passed the existing preflight and post-archive validators for the production endpoint, signed capabilities, extension metadata and credential exclusion. It uses an Apple Development identity. Xcode Cloud's separate App Store export validation remains in place. The backend, Groq adult-only opt-in, Redis and App Attest configuration are unchanged. No TestFlight upload or production merge was performed.

Reproduce the content and offline checks from this worktree.

```sh
python3 tools/seeded_exam_math.py --check
swift run -c release ValidateQuestionBank > /tmp/earnly-combined-coverage.json
diff -u docs/exam-bank-validation.json /tmp/earnly-combined-coverage.json
python3 tools/ap/validate.py --active --java-home /path/to/jdk/Contents/Home
swift test
```

[Combined content report](exam-bank-validation.json) · [Offline verification report](combined-offline-validation.json)
