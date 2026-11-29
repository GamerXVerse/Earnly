#!/usr/bin/env python3
"""Author, check, blind-review and merge question-bank content shards.

Shards are isolated JSON files that mirror the bundled resource schema:

    {"exam": "sat", "batch": "sat-m1", "passages": {}, "exhibits": {}, "questions": [...]}

`check` mirrors the Swift loader (ExamBank.swift), the rational evaluator
(MathVerification.swift) and the near-duplicate scan in `validationReport()`,
so authors find problems before content reaches the canonical resources. The
Swift validator remains the release gate; this tool never weakens it.
"""

import argparse
import hashlib
import json
import os
import re
import sys
from collections import Counter
from fractions import Fraction
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BANKS = ROOT / "Earnly" / "ExamBanks"
WORK = Path(os.environ.get("EARNLY_SHARDS", ROOT / ".content-shards"))
SHARDS = WORK / "shards"
QUARANTINE = WORK / "quarantine"
EXPORT = WORK / "catalog-export.json"

EXAM_TITLES = {"sat": "SAT", "psat": "PSAT/NMSQT", "act": "ACT"}
DIFFICULTIES = ("introductory", "intermediate", "advanced")
MATH_SECTIONS = ("Math", "Mathematics")
ID_PATTERN = re.compile(r"^[a-z0-9]+(-[a-z0-9]+)*$")
LETTER_REFERENCE = re.compile(r"\b(choice|option|answer)\s+\(?[A-D]\)?(?![a-z])|\([A-D]\)", re.IGNORECASE)

# Official skills that the original manifest did not yet name. `merge` adds an
# entry to curriculum.json only when merged content uses it, because the loader
# requires every manifest skill to be represented.
NEW_SKILLS = {
    exam: {
        "reading-and-writing-information-and-ideas-quantitative-evidence":
            ("Reading and Writing", "Information and Ideas", "Quantitative evidence"),
        "reading-and-writing-standard-english-conventions-verb-forms":
            ("Reading and Writing", "Standard English Conventions", "Verb forms"),
        "reading-and-writing-standard-english-conventions-plurals-and-possessives":
            ("Reading and Writing", "Standard English Conventions", "Plurals and possessives"),
        "reading-and-writing-standard-english-conventions-pronoun-clarity":
            ("Reading and Writing", "Standard English Conventions", "Pronoun clarity"),
        "math-problem-solving-and-data-analysis-two-variable-data":
            ("Math", "Problem-Solving and Data Analysis", "Two-variable data"),
        "math-problem-solving-and-data-analysis-conditional-probability":
            ("Math", "Problem-Solving and Data Analysis", "Conditional probability"),
        "math-geometry-and-trigonometry-right-triangles":
            ("Math", "Geometry and Trigonometry", "Right triangles"),
    }
    for exam in ("sat", "psat")
}
NEW_SKILLS["act"] = {
    "english-conventions-of-standard-english-verb-forms":
        ("English", "Conventions of Standard English", "Verb forms"),
    "english-conventions-of-standard-english-possessives":
        ("English", "Conventions of Standard English", "Possessives"),
    "english-conventions-of-standard-english-punctuation":
        ("English", "Conventions of Standard English", "Punctuation"),
    "mathematics-algebra-linear-inequalities": ("Mathematics", "Algebra", "Linear inequalities"),
    "mathematics-geometry-right-triangles-and-trigonometry":
        ("Mathematics", "Geometry", "Right triangles and trigonometry"),
    "mathematics-geometry-similarity": ("Mathematics", "Geometry", "Similarity"),
    "mathematics-functions-function-notation": ("Mathematics", "Functions", "Function notation"),
    "mathematics-functions-linear-functions": ("Mathematics", "Functions", "Linear functions"),
    "mathematics-statistics-and-probability-data-displays":
        ("Mathematics", "Statistics and Probability", "Data displays"),
    "mathematics-number-and-quantity-ratios-and-percents":
        ("Mathematics", "Number and Quantity", "Ratios and percents"),
    "reading-craft-and-structure-point-of-view": ("Reading", "Craft and Structure", "Point of view"),
    "reading-integration-of-knowledge-and-ideas-quantitative-information":
        ("Reading", "Integration of Knowledge and Ideas", "Quantitative information"),
    "reading-key-ideas-and-details-relationships": ("Reading", "Key Ideas and Details", "Relationships"),
}

# Final targets from the Phase 4.1 assignment.
SECTION_TARGETS = {
    ("SAT", "Reading and Writing"): 600, ("SAT", "Math"): 600,
    ("PSAT/NMSQT", "Reading and Writing"): 200, ("PSAT/NMSQT", "Math"): 200,
    ("ACT", "English"): 100, ("ACT", "Mathematics"): 100, ("ACT", "Reading"): 100, ("ACT", "Science"): 100,
}


# ---------------------------------------------------------------- utilities

def load_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def write_json(path, document):
    Path(path).write_text(json.dumps(document, indent=2, sort_keys=True, ensure_ascii=False) + "\n", encoding="utf-8")


def skills_for(exam):
    manifest = load_json(BANKS / "curriculum.json")
    skills = {key: (tag["section"], tag["domain"], tag["skill"]) for key, tag in manifest["exams"][exam]["skills"].items()}
    for key, tag in NEW_SKILLS.get(exam, {}).items():
        skills.setdefault(key, tag)
    return skills


def shard_paths(directory=SHARDS):
    return sorted(Path(directory).glob("*.json")) if Path(directory).exists() else []


# ------------------------------------------------- rational evaluator (mirror)

LIMIT = 1_000_000


def bounded(value):
    if value is None or abs(value.numerator) > LIMIT or value.denominator > LIMIT:
        return None
    return value


def parse_number(text):
    text = text.replace("−", "-")
    if re.fullmatch(r"-?[0-9]+\.[0-9]{1,4}", text):
        whole, fraction = text.lstrip("-").split(".")
        if int(whole) > LIMIT:
            return None
        magnitude = Fraction(int(whole) * 10 ** len(fraction) + int(fraction), 10 ** len(fraction))
        return bounded(-magnitude if text.startswith("-") else magnitude)
    parts = text.split("/")
    if not 1 <= len(parts) <= 2 or not re.fullmatch(r"[-+]?[0-9]+", parts[0]):
        return None
    numerator = int(parts[0])
    if not -LIMIT <= numerator <= LIMIT:
        return None
    denominator = 1
    if len(parts) == 2:
        if not re.fullmatch(r"[-+]?[0-9]+", parts[1]):
            return None
        denominator = int(parts[1])
        if not 1 <= denominator <= LIMIT:
            return None
    return bounded(Fraction(numerator, denominator))


def isqrt_exact(value):
    if value < 0:
        return None
    root = int(value ** 0.5)
    for candidate in (root - 1, root, root + 1):
        if candidate >= 0 and candidate * candidate == value:
            return candidate
    return None


def evaluate(expression):
    tokens = expression.split(" ")
    if not 1 <= len(tokens) <= 40:
        return None, "calculation must have 1-40 space-separated tokens"
    stack = []
    for token in tokens:
        number = parse_number(token)
        if number is not None:
            stack.append(number)
        elif token in ("sqrt", "floor"):
            if not stack:
                return None, f"missing operand for {token}"
            value = stack.pop()
            if token == "floor":
                result = Fraction(value.numerator // value.denominator)
            else:
                top, bottom = isqrt_exact(value.numerator), isqrt_exact(value.denominator)
                result = None if top is None or bottom is None else Fraction(top, bottom)
            if bounded(result) is None:
                return None, f"{token} of {value} is not an exact bounded rational"
            stack.append(result)
        elif token in ("+", "-", "*", "/"):
            if len(stack) < 2:
                return None, f"missing operands for {token}"
            right, left = stack.pop(), stack.pop()
            if token == "/" and right == 0:
                return None, "division by zero"
            result = {"+": left + right, "-": left - right, "*": left * right, "/": left / right if right else None}[token]
            if bounded(result) is None:
                return None, f"intermediate value out of range at {token}"
            stack.append(result)
        else:
            return None, f"unsupported token {token!r}"
    if len(stack) != 1:
        return None, "calculation leaves more than one value"
    return stack[0], None


def option_values(options, unit):
    values = []
    for answer in options:
        text = answer
        if unit:
            if not answer.endswith(" " + unit):
                return None
            text = answer[: -(len(unit) + 1)]
        value = parse_number(text)
        if value is None:
            return None
        values.append(value)
    return values


# ------------------------------------------------------ duplicate detection

def normalize(text):
    return " ".join("".join(ch if (ch.isalpha() or ch.isnumeric()) else " " for ch in text.lower()).split())


def shingles(text):
    tokens = ["#" if token and all(ch.isnumeric() for ch in token) else token for token in normalize(text).split(" ") if token]
    return {" ".join(tokens[i:i + 3]) for i in range(len(tokens) - 2)}


class Item:
    __slots__ = ("id", "exam", "passage", "exhibit", "stem", "legacy", "section", "topic", "source", "fingerprint", "stem_set", "full_set")

    def __init__(self, id, exam, passage, exhibit, stem, legacy, section, topic, source):
        self.id, self.exam, self.passage, self.exhibit, self.stem = id, exam, passage, exhibit, stem
        self.legacy, self.section, self.topic, self.source = legacy, section, topic, source
        title = exhibit.get("title") if exhibit else None
        self.fingerprint = normalize(" ".join(part for part in (passage, title, stem) if part))
        self.stem_set = shingles(stem)
        self.full_set = shingles(" ".join(part for part in (passage, title, stem) if part))


def similar(first, second):
    share = first.passage == second.passage and first.exhibit == second.exhibit
    a, b = (first.stem_set, second.stem_set) if share else (first.full_set, second.full_set)
    smaller, larger = min(len(a), len(b)), max(len(a), len(b))
    if smaller < 7 or smaller * 100 < larger * 82:
        return False
    overlap = len(a & b)
    return overlap * 100 >= (len(a) + len(b) - overlap) * 82


def catalog_items(exclude_canonical=False):
    items = []
    if EXPORT.exists():
        for row in load_json(EXPORT):
            exam = next(iter(row["exam"]))
            curriculum = (row.get("content") or {}).get("curriculum") or {}
            section = curriculum.get("section") or ((row.get("satMetadata") or {}).get("section"))
            items.append(Item(row["id"], exam, row.get("passage"), row.get("exhibit"), row["stem"],
                              row.get("content") is None, section, row["topic"], "catalog"))
    return items


def shard_items(path, document=None):
    document = document or load_json(path)
    exam = document["exam"]
    skills = skills_for(exam)
    items = []
    for question in document.get("questions", []):
        passage = document.get("passages", {}).get(question.get("passage")) if question.get("passage") else None
        exhibit = document.get("exhibits", {}).get(question.get("exhibit")) if question.get("exhibit") else None
        tag = skills.get(question.get("skill"), ("", "", ""))
        items.append(Item(question.get("id", ""), exam, passage, exhibit, question.get("stem", ""), False, tag[0], tag[2], Path(path).name))
    return items


# --------------------------------------------------------------- checking

def exhibit_errors(name, exhibit):
    errors = []
    columns, rows = exhibit.get("columns", []), exhibit.get("rows", [])
    if not exhibit.get("title") or not 2 <= len(columns) <= 6 or not rows:
        errors.append(f"exhibit {name}: needs a title, 2-6 columns and at least one row")
    if any(not column for column in columns) or len(set(columns)) != len(columns):
        errors.append(f"exhibit {name}: columns must be distinct and nonempty")
    if any(len(row) != len(columns) or any(not str(cell) for cell in row) for row in rows):
        errors.append(f"exhibit {name}: every row needs one nonempty string per column")
    if any(not isinstance(cell, str) for row in rows for cell in row):
        errors.append(f"exhibit {name}: cells must be strings")
    if exhibit.get("format") not in ("table", "barChart"):
        errors.append(f"exhibit {name}: format must be table or barChart")
    if exhibit.get("format") == "barChart":
        if len(columns) != 2 or len({row[0] for row in rows}) != len(rows):
            errors.append(f"exhibit {name}: bar charts need two columns and distinct labels")
        for row in rows:
            try:
                if float(row[1]) < 0:
                    raise ValueError
            except (ValueError, IndexError):
                errors.append(f"exhibit {name}: bar values must be nonnegative numbers")
                break
    return errors


def check_document(path, document, others):
    errors, warnings = [], []
    exam = document.get("exam")
    if exam not in EXAM_TITLES:
        return [f"exam must be one of {sorted(EXAM_TITLES)}"], warnings
    batch = document.get("batch", "")
    skills = skills_for(exam)
    canonical = load_json(BANKS / f"{exam}.json")
    passages, exhibits = document.get("passages", {}), document.get("exhibits", {})
    questions = document.get("questions", [])
    if not questions:
        errors.append("shard has no questions")
    for key, text in passages.items():
        if not ID_PATTERN.match(key) or not key.startswith(batch + "-"):
            errors.append(f"passage key {key!r} must be lowercase-hyphenated and start with {batch}-")
        if len(text) < 35:
            errors.append(f"passage {key} is shorter than 35 characters")
        if key in canonical["passages"]:
            errors.append(f"passage key {key} already exists in {exam}.json")
    for key, exhibit in exhibits.items():
        if not key.startswith(batch + "-"):
            errors.append(f"exhibit key {key!r} must start with {batch}-")
        if key in canonical["exhibits"]:
            errors.append(f"exhibit key {key} already exists in {exam}.json")
        errors += exhibit_errors(key, exhibit)
    used_passages = {q.get("passage") for q in questions if q.get("passage")}
    used_exhibits = {q.get("exhibit") for q in questions if q.get("exhibit")}
    for key in set(passages) - used_passages:
        errors.append(f"passage {key} is not referenced by any question")
    for key in set(exhibits) - used_exhibits:
        errors.append(f"exhibit {key} is not referenced by any question")

    taken_ids = {item.id for item in others}
    seen_ids = set()
    for q in questions:
        qid = q.get("id", "<missing id>")
        where = f"{qid}:"
        allowed = {"id", "skill", "difficulty", "stem", "options", "key", "explanation", "passage", "exhibit", "calculation", "unit", "provenance"}
        if set(q) - allowed:
            errors.append(f"{where} unknown fields {sorted(set(q) - allowed)}")
        if not ID_PATTERN.match(qid) or not qid.startswith(f"{batch}-") or not qid.startswith(f"{exam}-"):
            errors.append(f"{where} id must be lowercase-hyphenated and start with {batch}-")
        if qid in taken_ids or qid in seen_ids:
            errors.append(f"{where} duplicate id")
        seen_ids.add(qid)
        tag = skills.get(q.get("skill"))
        if not tag:
            errors.append(f"{where} unknown skill {q.get('skill')!r} for {exam}")
            continue
        if q.get("difficulty") not in DIFFICULTIES:
            errors.append(f"{where} difficulty must be one of {DIFFICULTIES}")
        stem, options, key = q.get("stem", ""), q.get("options", []), q.get("key")
        if not stem.strip():
            errors.append(f"{where} empty stem")
        if not isinstance(options, list) or len(options) != 4 or not all(isinstance(o, str) for o in options):
            errors.append(f"{where} needs exactly four string options")
            continue
        clean = [" ".join(o.lower().split()) for o in options]
        if len(set(clean)) != 4 or any(not c for c in clean):
            errors.append(f"{where} options must be nonempty and distinct")
        if not isinstance(key, int) or not 0 <= key <= 3:
            errors.append(f"{where} key must be an integer 0-3")
            continue
        explanation = q.get("explanation", "").strip()
        if len(explanation) < 40:
            errors.append(f"{where} explanation must justify the key in at least 40 characters")
        if LETTER_REFERENCE.search(explanation) or LETTER_REFERENCE.search(stem):
            errors.append(f"{where} do not refer to choices by letter; options are reordered")
        if any(re.match(r"^\(?[A-D][).:]\s", o) for o in options):
            errors.append(f"{where} options must not carry letter labels")
        if q.get("passage") and q["passage"] not in passages:
            errors.append(f"{where} passage {q['passage']} is not defined in this shard")
        if q.get("exhibit") and q["exhibit"] not in exhibits:
            errors.append(f"{where} exhibit {q['exhibit']} is not defined in this shard")
        if q.get("provenance") not in (None, "original", "deterministicTemplate"):
            errors.append(f"{where} provenance must be original or deterministicTemplate")
        if tag[0] in MATH_SECTIONS:
            calculation, unit = q.get("calculation"), q.get("unit")
            if not isinstance(calculation, str):
                errors.append(f"{where} math items need an RPN calculation")
                continue
            if not any(token in ("+", "-", "*", "/", "sqrt", "floor") for token in calculation.split(" ")):
                errors.append(f"{where} calculation must derive the key from the problem's quantities, not restate it")
            value, problem = evaluate(calculation)
            if problem:
                errors.append(f"{where} calculation {calculation!r}: {problem}")
                continue
            values = option_values(options, unit)
            if values is None:
                errors.append(f"{where} every option must be an exact number (integer, a/b, or terminating decimal)"
                              + (f" followed by ' {unit}'" if unit else ""))
                continue
            if len(set(values)) != 4:
                errors.append(f"{where} two options have the same numeric value")
            if values[key] != value:
                matches = [i for i, v in enumerate(values) if v == value]
                errors.append(f"{where} calculation gives {value}, but keyed option is {options[key]!r}"
                              + (f"; it matches option index {matches[0]}" if matches else "; no option matches"))
            numbers = set(re.findall(r"[0-9]+(?:\.[0-9]+)?", calculation))
            context = stem + " " + (passages.get(q.get("passage"), "") if q.get("passage") else "")
            if q.get("exhibit") and q["exhibit"] in exhibits:
                context += " " + json.dumps(exhibits[q["exhibit"]])
            stem_numbers = set(re.findall(r"[0-9]+(?:\.[0-9]+)?", context.replace(",", "")))
            if stem_numbers and not numbers & stem_numbers:
                warnings.append(f"{where} calculation uses none of the numbers in the stem; confirm it encodes the problem")
        else:
            if "calculation" in q or "unit" in q or q.get("provenance") == "deterministicTemplate":
                errors.append(f"{where} non-math items must not carry calculation, unit or template provenance")

    mine = shard_items(path, document)
    fingerprints = {}
    for item in others:
        fingerprints.setdefault(item.fingerprint, item.id)
    for index, item in enumerate(mine):
        if item.fingerprint in fingerprints:
            errors.append(f"{item.id}: exact duplicate of {fingerprints[item.fingerprint]}")
        fingerprints.setdefault(item.fingerprint, item.id)
        for other in others + mine[:index]:
            if other.id != item.id and similar(item, other):
                errors.append(f"{item.id}: near-duplicate (>=82% trigram overlap) of {other.id} [{other.source}]; rewrite the wording or scenario")
    return errors, warnings


def other_items(path):
    items = [item for item in catalog_items()]
    for other in shard_paths():
        if other.resolve() != Path(path).resolve():
            try:
                items += shard_items(other)
            except (json.JSONDecodeError, KeyError):
                pass
    return items


def summarize(document):
    exam = document["exam"]
    skills = skills_for(exam)
    by_skill = Counter(skills.get(q.get("skill"), ("?", "?", q.get("skill")))[2] for q in document["questions"])
    by_difficulty = Counter(q.get("difficulty") for q in document["questions"])
    by_key = Counter(q.get("key") for q in document["questions"])
    return (f"{len(document['questions'])} questions; difficulty {dict(by_difficulty)}; key positions {dict(sorted(by_key.items()))}\n"
            + "\n".join(f"  {count:3d}  {skill}" for skill, count in sorted(by_skill.items())))


def command_check(args):
    failed = False
    for path in args.shards:
        try:
            document = load_json(path)
        except json.JSONDecodeError as error:
            print(f"{path}: invalid JSON: {error}")
            failed = True
            continue
        errors, warnings = check_document(path, document, other_items(path))
        print(f"== {path}")
        for warning in warnings:
            print("  warning:", warning)
        for error in errors:
            print("  ERROR:", error)
        if not errors:
            print("  OK —", summarize(document))
        failed |= bool(errors)
    sys.exit(1 if failed else 0)


# ------------------------------------------------------------ arrangement

def arrange_document(document):
    """Sort numeric choices ascending (exam convention) and balance verbal key positions."""
    skills = skills_for(document["exam"])
    verbal = []
    for q in document["questions"]:
        tag = skills.get(q.get("skill"))
        if tag and tag[0] in MATH_SECTIONS:
            values = option_values(q["options"], q.get("unit"))
            if values is None:
                continue
            correct = q["options"][q["key"]]
            order = sorted(range(4), key=lambda i: values[i])
            q["options"] = [q["options"][i] for i in order]
            q["key"] = q["options"].index(correct)
        else:
            verbal.append(q)
    # ACT English keeps "NO CHANGE" first, as on the exam; when it is the key the item stays put.
    fixed = [q for q in verbal if q["options"][0] == "NO CHANGE" and q["key"] == 0]
    verbal = [q for q in verbal if q not in fixed]
    verbal.sort(key=lambda q: hashlib.sha256(q["id"].encode()).hexdigest())
    for block in range(0, len(verbal), 4):
        seed = hashlib.sha256(f"{document['batch']}:{block}".encode()).digest()
        positions = sorted(range(4), key=lambda i: seed[i])
        for q, target in zip(verbal[block:block + 4], positions):
            anchored = "NO CHANGE" in q["options"]
            if anchored:
                q["options"].remove("NO CHANGE")
                q["key"] -= 1
                target = 1 + target % 3
            correct = q["options"].pop(q["key"])
            q["options"].insert(target - 1 if anchored else target, correct)
            if anchored:
                q["options"].insert(0, "NO CHANGE")
            q["key"] = target
    return document


def command_arrange(args):
    for path in args.shards:
        document = arrange_document(load_json(path))
        write_json(path, document)
        print(f"arranged {path}: key positions {dict(sorted(Counter(q['key'] for q in document['questions']).items()))}")


# ------------------------------------------------------------ blind review

def command_blind(args):
    document = load_json(args.shard)
    skills = skills_for(document["exam"])
    shown_passages = set()
    wanted = set(args.ids or [])
    for q in document["questions"]:
        if wanted and q["id"] not in wanted:
            continue
        tag = skills.get(q["skill"], ("?", "?", q["skill"]))
        print("=" * 72)
        print(f"ID: {q['id']}   [{EXAM_TITLES[document['exam']]} / {tag[0]} / {tag[1]} / {tag[2]} / {q['difficulty']}]")
        if q.get("passage"):
            label = q["passage"]
            if label in shown_passages and not args.repeat_passages:
                print(f"PASSAGE: (same as {label}, shown earlier)")
            else:
                print(f"PASSAGE [{label}]:\n{document['passages'][label]}")
                shown_passages.add(label)
        if q.get("exhibit"):
            exhibit = document["exhibits"][q["exhibit"]]
            print(f"EXHIBIT ({exhibit['format']}): {exhibit['title']}")
            print("  " + " | ".join(exhibit["columns"]))
            for row in exhibit["rows"]:
                print("  " + " | ".join(row))
        print(f"QUESTION: {q['stem']}")
        for letter, option in zip("ABCD", q["options"]):
            print(f"  {letter}) {option}")


def command_combine(args):
    """Assemble part files (each a shard-shaped document) into one shard."""
    combined = None
    for path in args.parts:
        part = load_json(path)
        if combined is None:
            combined = {"exam": part["exam"], "batch": part["batch"], "passages": {}, "exhibits": {}, "questions": []}
        if (part["exam"], part["batch"]) != (combined["exam"], combined["batch"]):
            sys.exit(f"{path} belongs to a different exam or batch")
        for field in ("passages", "exhibits"):
            for key, value in part.get(field, {}).items():
                if key in combined[field] and combined[field][key] != value:
                    sys.exit(f"{path}: conflicting {field[:-1]} {key}")
                combined[field][key] = value
        combined["questions"] += part.get("questions", [])
    SHARDS.mkdir(parents=True, exist_ok=True)
    write_json(args.output, combined)
    print(f"wrote {args.output} with {len(combined['questions'])} questions")


def command_compare(args):
    """Compare a blind reviewer's answers with the keys; the model never does this arithmetic."""
    document = load_json(args.shard)
    answers = load_json(args.answers)
    rows = answers["answers"] if isinstance(answers, dict) else answers
    by_id = {row["id"]: row for row in rows}
    letters = "ABCD"
    agree = mismatched = missing = flagged = 0
    for q in document["questions"]:
        row = by_id.get(q["id"])
        if args.ids and q["id"] not in args.ids:
            continue
        if row is None:
            missing += 1
            print(f"MISSING  {q['id']}: reviewer gave no answer")
            continue
        answer = str(row.get("answer", "")).strip().upper()[:1]
        issue = (row.get("issues") or "").strip()
        if answer != letters[q["key"]]:
            mismatched += 1
            print(f"MISMATCH {q['id']}: reviewer {answer or '?'} ({row.get('confidence', '?')}), key {letters[q['key']]}"
                  + (f" | reviewer note: {issue}" if issue else ""))
        else:
            agree += 1
            if issue:
                flagged += 1
                print(f"FLAGGED  {q['id']}: agrees with key | reviewer note: {issue}")
    print(f"SUMMARY agree={agree} mismatched={mismatched} missing={missing} flagged_but_agreeing={flagged}")


# ---------------------------------------------------------- quarantining

def prune(document):
    used_passages = {q.get("passage") for q in document["questions"]}
    used_exhibits = {q.get("exhibit") for q in document["questions"]}
    document["passages"] = {k: v for k, v in document.get("passages", {}).items() if k in used_passages}
    document["exhibits"] = {k: v for k, v in document.get("exhibits", {}).items() if k in used_exhibits}


def command_quarantine(args):
    document = load_json(args.shard)
    QUARANTINE.mkdir(parents=True, exist_ok=True)
    target = QUARANTINE / Path(args.shard).name
    held = load_json(target) if target.exists() else {"exam": document["exam"], "batch": document["batch"], "items": []}
    keep = []
    for q in document["questions"]:
        if q["id"] in args.ids:
            held["items"].append({
                "reason": args.reason, "question": q,
                "passage": document["passages"].get(q.get("passage")) if q.get("passage") else None,
                "exhibit": document["exhibits"].get(q.get("exhibit")) if q.get("exhibit") else None,
            })
        else:
            keep.append(q)
    missing = set(args.ids) - {q["id"] for q in document["questions"]}
    if missing:
        sys.exit(f"not found: {sorted(missing)}")
    document["questions"] = keep
    prune(document)
    write_json(args.shard, document)
    write_json(target, held)
    print(f"quarantined {len(args.ids)} item(s) to {target}; {len(keep)} remain")


# ------------------------------------------------------------------ merge

def command_merge(args):
    manifest_path = BANKS / "curriculum.json"
    manifest = load_json(manifest_path)
    banks = {}
    merged = Counter()
    for path in args.shards:
        document = load_json(path)
        exam = document["exam"]
        errors, _ = check_document(path, document, other_items(path) if not args.skip_duplicate_scan else [])
        if errors:
            sys.exit(f"{path} fails checks; run `check` first:\n  " + "\n  ".join(errors[:20]))
        bank = banks.setdefault(exam, load_json(BANKS / f"{exam}.json"))
        ids = {q["id"] for q in bank["questions"]}
        for key, text in document["passages"].items():
            if key in bank["passages"]:
                sys.exit(f"passage collision {key}")
            bank["passages"][key] = text
        for key, exhibit in document["exhibits"].items():
            if key in bank["exhibits"]:
                sys.exit(f"exhibit collision {key}")
            bank["exhibits"][key] = exhibit
        skills = manifest["exams"][exam]["skills"]
        for q in document["questions"]:
            if q["id"] in ids:
                sys.exit(f"id collision {q['id']}")
            if q["skill"] not in skills:
                section, domain, skill = NEW_SKILLS[exam][q["skill"]]
                skills[q["skill"]] = {"section": section, "domain": domain, "skill": skill}
            record = {k: v for k, v in q.items() if v is not None}
            record.setdefault("provenance", "original")
            if record["provenance"] == "original":
                record.pop("provenance")
            bank["questions"].append(record)
            ids.add(q["id"])
        merged[exam] += len(document["questions"])
    for exam, bank in banks.items():
        write_json(BANKS / f"{exam}.json", bank)
    write_json(manifest_path, manifest)
    print("merged", dict(merged))


# ------------------------------------------------------------------ stats

def command_stats(args):
    counts = Counter()
    domains = Counter()
    difficulty = Counter()
    for row in load_json(EXPORT):
        exam = EXAM_TITLES[next(iter(row["exam"]))]
        curriculum = (row.get("content") or {}).get("curriculum") or {}
        section = curriculum.get("section") or (row.get("satMetadata") or {}).get("section")
        domain = curriculum.get("domain") or (row.get("satMetadata") or {}).get("domain")
        counts[(exam, section)] += 1
        domains[(exam, section, domain)] += 1
        difficulty[row["difficulty"]] += 1
    pending = Counter()
    for path in shard_paths():
        document = load_json(path)
        skills = skills_for(document["exam"])
        for q in document["questions"]:
            section, domain, _ = skills.get(q["skill"], ("?", "?", "?"))
            key = (EXAM_TITLES[document["exam"]], section)
            pending[key] += 1
            domains[(key[0], section, domain)] += 1
            difficulty[q["difficulty"]] += 1
    total = 0
    print(f"{'section':45s} {'catalog':>8s} {'shards':>7s} {'total':>6s} {'target':>7s} {'deficit':>8s}")
    for key, target in SECTION_TARGETS.items():
        have = counts[key] + pending[key]
        total += have
        print(f"{' / '.join(key):45s} {counts[key]:8d} {pending[key]:7d} {have:6d} {target:7d} {max(0, target - have):8d}")
    print(f"{'TOTAL':45s} {sum(counts.values()):8d} {sum(pending.values()):7d} {total:6d} {2000:7d} {max(0, 2000 - total):8d}")
    all_items = sum(difficulty.values())
    print("difficulty:", {k: f"{v} ({100 * v / all_items:.1f}%)" for k, v in sorted(difficulty.items())})
    if args.domains:
        for key, value in sorted(domains.items()):
            print(f"  {value:4d}  {' / '.join(key)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    check = commands.add_parser("check", help="validate shards against loader, math and duplicate rules")
    check.add_argument("shards", nargs="+")
    check.set_defaults(run=command_check)
    arrange = commands.add_parser("arrange", help="sort numeric choices and balance verbal key positions")
    arrange.add_argument("shards", nargs="+")
    arrange.set_defaults(run=command_arrange)
    blind = commands.add_parser("blind", help="print a shard without keys, explanations or calculations")
    blind.add_argument("shard")
    blind.add_argument("--repeat-passages", action="store_true")
    blind.add_argument("--ids", nargs="*", help="only print these question IDs")
    blind.set_defaults(run=command_blind)
    combine = commands.add_parser("combine", help="assemble part files into one shard")
    combine.add_argument("output")
    combine.add_argument("parts", nargs="+")
    combine.set_defaults(run=command_combine)
    compare = commands.add_parser("compare", help="compare blind answers with the keyed answers")
    compare.add_argument("shard")
    compare.add_argument("answers")
    compare.add_argument("--ids", nargs="*")
    compare.set_defaults(run=command_compare)
    quarantine = commands.add_parser("quarantine", help="move rejected items out of a shard with a reason")
    quarantine.add_argument("shard")
    quarantine.add_argument("ids", nargs="+")
    quarantine.add_argument("--reason", required=True)
    quarantine.set_defaults(run=command_quarantine)
    merge = commands.add_parser("merge", help="append checked shards to the canonical resources")
    merge.add_argument("shards", nargs="+")
    merge.add_argument("--skip-duplicate-scan", action="store_true", help="Swift validator still scans")
    merge.set_defaults(run=command_merge)
    stats = commands.add_parser("stats", help="counts and deficits for catalog export plus pending shards")
    stats.add_argument("--domains", action="store_true")
    stats.set_defaults(run=command_stats)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
