# Earnly exam content authoring guide

This guide governs every SAT, PSAT/NMSQT and ACT practice item added to the offline banks in `Earnly/ExamBanks/`. It is written for content authors and reviewers, human or AI. Items are original practice material. They are not official College Board or ACT content and must never be presented as such.

## 1. Non-negotiable rules

1. **Original work only.** Do not copy, closely paraphrase, or reconstruct questions or passages from Bluebook, College Board, ACT, Khan Academy, or any commercial preparation source. Do not reuse a published item and change its numbers. Write new passages, scenarios, and distractors.
2. **No fabricated sources.** Never cite real journals, papers, books, or datasets. Never attribute an invented finding, quotation, or opinion to a real person, company, or institution. Hypothetical studies use fictional researchers (for example, "ecologist Mara Okafor") and must be framed so a student can tell the data are hypothetical when they would not be widely accepted fact. General science, history, and economics content must be accurate and widely accepted. If you are unsure about a fact, use a fictional setting instead.
3. **Exactly one defensible answer.** A careful expert using only the passage, exhibit, stated data, standard grammar conventions, and exam-level knowledge must reach the key and reject every distractor. Reject items in which two transitions, two grammatical forms, or two interpretations could reasonably be accepted.
4. **Plausible distractors.** Every wrong option reflects a specific misreading, misconception, or calculation error. Do not include joke options or options that are obviously off-topic. Keep the options parallel in grammar and similar in length so the key is not given away.
5. **No superficial variants.** Each item has its own scenario, wording, and reasoning. Do not change only names or numbers in an existing item. The tooling rejects stems or passages with 82% or more trigram overlap with any item already in the catalog or another shard.
6. **Explanations match the item.** Explain in one to three sentences why the key is correct and why the most tempting distractor fails, using the actual numbers and wording. Never refer to a choice by letter or position. The tooling reorders options.
7. **Labels are editorial estimates.** Difficulty is an editorial judgment, not a calibrated score. Use these definitions:
   - `introductory`: one step of direct comprehension, a single convention, or a one-step computation.
   - `intermediate`: two or three steps, a closer distractor, or interpreting a representation.
   - `advanced`: integration of several ideas, subtle inference, or a non-routine setup with strong distractors. Make items harder through the reasoning required, not through verbose wording or tedious arithmetic.

## 2. Files and commands

Work only in `.content-shards/`. Never edit `Earnly/ExamBanks/*.json`, the tools, or tests, and never run git commands.

1. Write part files of at most 20 questions each: `.content-shards/parts/<batch>.part1.json`, `.part2.json`, and so on. Each part is a complete shard-shaped document.

   ```json
   {
     "exam": "sat",
     "batch": "sat-ii1",
     "passages": {"sat-ii1-kelp-forests": "Passage text ..."},
     "exhibits": {"sat-ii1-kelp-table": {"title": "...", "format": "table", "columns": ["A", "B"], "rows": [["1", "2"]]}},
     "questions": [
       {
         "id": "sat-ii1-kelp-forests-main-idea",
         "skill": "reading-and-writing-information-and-ideas-central-ideas",
         "difficulty": "intermediate",
         "passage": "sat-ii1-kelp-forests",
         "stem": "Which choice best states the main idea of the text?",
         "options": ["...", "...", "...", "..."],
         "key": 0,
         "explanation": "..."
       }
     ]
   }
   ```

2. Combine, arrange, and check the parts:

   ```sh
   python3 tools/exam_shards.py combine .content-shards/shards/<batch>.json .content-shards/parts/<batch>.part*.json
   python3 tools/exam_shards.py arrange .content-shards/shards/<batch>.json
   python3 tools/exam_shards.py check .content-shards/shards/<batch>.json
   ```

   `arrange` sorts numeric choices in ascending order, following exam convention. It balances the position of verbal keys and keeps ACT English `NO CHANGE` first. Fix every `ERROR` and repeat until the shard passes. You can fix the part files and recombine, or edit the shard directly and run `arrange` and `check` again. Read every warning.

### Field rules

- `id`: `<batch>-<descriptive-slug>`, using lowercase letters, digits, and hyphens. Passage and exhibit keys use the same `<batch>-` prefix.
- `skill`: one of the skill codes assigned to the batch.
- `options`: four distinct strings without letter labels. `key` is the 0-based index of the correct option.
- Every passage and exhibit in a shard must be referenced. Passages must contain at least 35 characters. Use `\n` for line breaks, such as bulleted notes or a "Text 1 / Text 2" pair. Passages display as plain text without underlining, italics, or Markdown.
- **All questions that share a passage must reference the same exhibit, or none of them may reference an exhibit.** The validator compares only the stems of items with the same passage and exhibit. It compares full context otherwise, so a shared passage paired with different exhibits looks like a duplicate.
- Exhibits use `"format": "table"` with 2–6 columns of string cells, or `"format": "barChart"` with exactly two columns, distinct labels, and nonnegative numbers in the second column.

### Math items (SAT/PSAT `Math`, ACT `Mathematics`)

The app verifies every math key with an independent exact-rational evaluator.

- **Every option must be an exact number:** an integer, a fraction `a/b`, or a terminating decimal with up to 4 places. Write negatives with `−` (U+2212) or `-`. If the item sets `"unit": "cm"`, every option must be `<number> cm`. Options must have four distinct numeric values. `2/4` and `0.5` count as the same value.
- Therefore phrase every question with a numeric answer, as SAT student-produced responses and many multiple-choice items do. Ask for "the value of x," "the value of k," "how many," "the y-coordinate," "the sum of the solutions," "the positive solution," or "the value of b if the expression equals 6x² + bx − 20 for all x." If an answer is irrational, ask for a rational quantity instead, such as the square of a length, the coefficient a in a√3, or k when the area is kπ.
- `calculation` is a Reverse Polish Notation proof that **derives the key from the problem's given quantities along the solution path.** Use space-separated numbers and `+ - * / sqrt floor`. For example, 3x + 4 = 19 becomes `19 4 - 3 /`. A bare answer is rejected. `sqrt` accepts only exact perfect-square rationals. Use at most 40 tokens and keep every intermediate value within ±1,000,000 with a denominator of at most 1,000,000. A reviewer must be able to map each step to the problem statement.
- Distractors should be values a student gets from a specific error, such as a sign slip, solving for the wrong quantity, using the wrong formula, or stopping one step early.
- Use a table exhibit for data-analysis items when it makes the item more authentic. Tables can show frequency distributions, two-way tables, or values of a function.

## 3. SAT and PSAT/NMSQT Reading and Writing

Each item has **its own short passage**, or a passage pair, and asks one question, following the digital SAT format. SAT passages contain 25–150 words. PSAT/NMSQT passages contain 25–110 words and use more concrete topics, slightly less dense vocabulary, and more direct inference. Rotate subjects across literature using original prose or verse written for this bank, history, social studies, economics, the natural sciences, technology, and the arts. Name people and places from many cultures.

Use these exam-style stems, varied as appropriate:

| Skill | Stem pattern and requirements |
| --- | --- |
| Central ideas | "Which choice best states the main idea of the text?" Distractors are too narrow, too broad, or distort the text. |
| Textual evidence | Use a claim or hypothesis, then ask: "Which finding, if true, would most directly support/weaken the researcher's claim?" Or ask: "Which quotation from the text most effectively illustrates the claim?" Write original quotations. |
| Quantitative evidence | Use a passage and a table or bar chart, then ask: "Which choice most effectively uses data from the table to complete the statement/support the claim?" Distractors are true of the data but irrelevant, or they misread the data. |
| Inferences | End the text with "______", then ask: "Which choice most logically completes the text?" |
| Words in context | Include a blank "______" and ask: "Which choice completes the text with the most logical and precise word or phrase?" Or ask: "As used in the text, what does the word 'x' most nearly mean?" Use vocabulary common in academic writing, not obscure words. |
| Text structure | "Which choice best describes the overall structure of the text?" or "Which choice best describes the function of the underlined sentence?" Quote the sentence in the stem because the app has no underlining. |
| Text purpose | "Which choice best states the main purpose of the text?" |
| Cross-text connections | Label Text 1 and Text 2, then ask: "Based on the texts, how would the author of Text 2 most likely respond to ... in Text 1?" |
| Rhetorical synthesis | Write bulleted notes, then: "The student wants to [specific goal]. Which choice most effectively uses relevant information from the notes to accomplish this goal?" Each option should be accurate to the notes. Only one meets the goal. |
| Transitions | Include a blank, then ask: "Which choice completes the text with the most logical transition?" The logical relationship must exclude every other option. Do not offer two synonyms, such as "however" and "nevertheless." |
| Standard English Conventions | Include a blank, then ask: "Which choice completes the text so that it conforms to the conventions of Standard English?" Test boundaries with periods, semicolons, colons, commas, dashes, comma splices, run-ons, fragments, and supplements. Test form, structure, and sense through subject–verb agreement, pronoun–antecedent agreement and clarity, verb tense and form, plurals and possessives, and modifier placement. Make exactly one option grammatical. |

## 4. SAT and PSAT/NMSQT Math

Cover the College Board domains.

- **Algebra:** linear equations in one and two variables, linear functions including slope, intercepts, and context interpretation, systems of two linear equations including the number of solutions, and linear inequalities in context.
- **Advanced Math:** equivalent expressions including factoring, expanding, rational exponents, and rational expressions. Include nonlinear equations and systems such as quadratic, radical, rational, and absolute-value equations. Include nonlinear functions such as quadratics in vertex and factored forms, exponential growth and decay, polynomial zeros, and function notation and transformations.
- **Problem-Solving and Data Analysis:** ratios, rates, proportions, units, percentages, one-variable statistics, two-variable data and linear or exponential models, probability and conditional probability from two-way tables, and inference from samples and margins of error.
- **Geometry and Trigonometry:** area and volume, lines, angles, and triangles, right triangles and the Pythagorean theorem, special right triangles, sine, cosine, and tangent, similar triangles, and circles. Circle topics include arc length, sector area, central and inscribed angles, radians, and circle equations.

Write PSAT/NMSQT items against PSAT/NMSQT content and difficulty. Use more concrete linear models, fewer multi-constraint systems, simpler exponential and quadratic contexts, no radians or circle equations in standard form, and a lower advanced ceiling. Do not copy SAT items into PSAT/NMSQT.

## 5. ACT

ACT items are organized into passage groups.

- **English:** Write 250–400-word original essays with numbered sentences such as `[1] ... [2] ...`. Add paragraph breaks with `\n\n`. Support 8–9 questions per passage across the assigned skills. Quote the targeted words in the stem, for example, `In sentence [4], which choice best replaces "who's"?`. Make `NO CHANGE` the first option for replacement questions, and key it when the original is correct for about 15–25% of those items. Rhetorical items can use "Should the writer add/delete ...?" with options beginning "Yes, because ..." and "No, because ...". Each passage needs a coherent topic and a single intended correct revision per question.
- **Reading:** Write 350–550-word original passages with paragraph breaks. Each batch includes one literary narrative, one social science passage, one humanities passage, and one natural science passage. Include a paired-passage set labeled Passage A and Passage B for comparing perspectives, and at least one passage with a small table for quantitative information. Support 8–11 questions per passage. Refer to locations by paragraph, such as "in the third paragraph". Do not use line numbers.
- **Science:** Create internally consistent fictional experiments. Use the formats of data representation, research summaries with Study 1 and Study 2, and conflicting viewpoints with Scientist 1 and Scientist 2 or Student 1 and Student 2. Each passage has **one** exhibit, a table of up to six columns or a bar chart. Put other results in the passage text. Write 5–8 questions per passage covering data reading, trends, interpolation and extrapolation, independent, dependent, and controlled variables, confounds, the purpose of controls, predictions, and which viewpoint the data support. Use realistic units and magnitudes. Explanations must cite the specific values used.
- **Mathematics:** Write varied, self-contained items using the rules in Section 2. Cover content from pre-algebra through basic trigonometry. The app uses four options, although the ACT uses five. Include realistic modeling contexts for Integrating Essential Skills.

## 6. Independent review

Each batch receives three checks.

1. **Blind solve:** A reviewer who has not seen the keys runs `python3 tools/exam_shards.py blind <shard>`, answers every item, and records ambiguity, multiple defensible answers, unsupported claims, inaccurate facts, weak distractors, wrong skill labels, and implausible difficulty labels.
2. **Adjudication:** `python3 tools/exam_shards.py compare <shard> <answers.json>` lists disagreements deterministically. An adjudicator with key access fixes each disagreement or flagged item, or moves it to quarantine with `python3 tools/exam_shards.py quarantine <shard> <id> --reason "..."`. The adjudicator also confirms that each math `calculation` corresponds to the words of the problem and that every explanation matches its key.
3. **Recheck:** A fresh blind reviewer solves every item the adjudicator changed. Items that still disagree with the key are quarantined.

This process includes programmatic math verification and AI editorial review. It is **not** human educator review. Every item still requires independent educator sign-off before release.
