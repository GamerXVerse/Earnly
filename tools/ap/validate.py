#!/usr/bin/env python3
"""Assemble inactive AP shards into a temporary copy and exercise Earnly's validator."""

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
AP = ROOT / "content/ap"
TARGETS = {
    "calculus-ab": (300, 8), "precalculus": (250, 3), "computer-science-a": (300, 4),
    "biology": (250, 8), "physics-1": (250, 8), "chemistry": (250, 9), "us-history": (300, 9),
}
DIFFICULTIES = {"introductory", "intermediate", "advanced"}
CALCULATOR_SUBJECTS = {"calculus-ab", "precalculus", "physics-1", "chemistry"}
CALCULATOR_MODES = {"required", "permitted", "notPermitted"}
JAVA_DIAGNOSTICS = {
    "error-narrow": "compiler.err.prob.found.req",
    "error-scope": "compiler.err.cant.resolve",
    "error-access": "compiler.err.report.access",
}


def read(path):
    def unique_keys(pairs):
        result = dict(pairs)
        if len(result) != len(pairs):
            raise ValueError(f"Duplicate JSON property in {path}")
        return result
    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_keys)


def write(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def verify_java(item, passage, java_home, scratch):
    suffix = item["id"].split("ap-computer-science-a-", 1)[1]
    picked = item["options"][item["key"]]
    body, separator, helper = passage.partition("\n// TYPE\n")
    # Use exactly the displayed code, moving only the marked helper type outside main.
    source = f"public class Probe {{ public static void main(String[] args) {{\n{body}\n}} }}\n{helper}"
    (scratch / "Probe.java").write_text(source, encoding="utf-8")
    compiler = subprocess.run(
        [str(java_home / "bin/javac"), "--release", "17", "-proc:none", "-XDrawDiagnostics", "Probe.java"],
        cwd=scratch, capture_output=True, text=True, timeout=20,
    )
    mode = item["java"]["mode"]
    if mode == "compileError":
        expected = JAVA_DIAGNOSTICS[suffix]
        if compiler.returncode != 1 or expected not in compiler.stderr or not picked.startswith("Compilation fails"):
            raise ValueError(f"{item['id']}: expected {expected}, got {compiler.stderr.strip()}")
        return "javaCompileError"
    if mode != "output":
        raise ValueError(f"{item['id']}: invalid Java verification mode")
    if compiler.returncode != 0:
        raise ValueError(f"{item['id']}: {compiler.stderr.strip()}")
    ran = subprocess.run(
        [str(java_home / "bin/java"), "-cp", ".", "Probe"], cwd=scratch,
        capture_output=True, text=True, timeout=5, check=True,
    )
    expected = re.fullmatch(r"It prints (.+)\.", picked)
    if ran.stdout.rstrip("\r\n") != (expected.group(1) if expected else picked):
        raise ValueError(f"{item['id']}: printed {ran.stdout.strip()!r}, answer key was {picked!r}")
    return "javaOutput"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--java-home", required=True, type=lambda value: Path(value).resolve())
    parser.add_argument("--write-report", action="store_true")
    parser.add_argument("--active", action="store_true", help="Verify the release bundle against the AP source shards")
    args = parser.parse_args()
    build = ROOT / ".build"
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="ap-assembly-", dir=build) as name:
        scratch = Path(name)
        java = scratch / "java"
        java.mkdir()
        package = scratch / "package"
        package.mkdir()
        shutil.copy(ROOT / "Package.swift", package)
        for target in ("Earnly", "EarnlyTests", "tools"):
            shutil.copytree(ROOT / target, package / target)
        assets = package / "Earnly/ExamBanks"
        manifest = read(assets / "curriculum.json")
        fragment = {"schemaVersion": 1, "exams": {}}
        report = {"schemaVersion": 1, "status": "validatedDevelopmentContent",
                  "subjects": {}, "independentHumanEducatorReviews": 0, "rejectedItemsInFinalSet": 0,
                  "productionActivated": False}
        for subject, (target, unit_count) in TARGETS.items():
            filename = f"ap-{subject}"
            shard = read(AP / (filename + ".json"))
            exam = f"ap:{subject}"
            if not args.active and exam in manifest["exams"]:
                raise ValueError(f"Refusing to replace existing exam {exam}")
            fragment["exams"][exam] = {"file": filename, "skills": shard["skills"]}
            units, difficulty, verification, calculator = Counter(), Counter(), Counter(), Counter()
            for item in shard["questions"]:
                tag = shard["skills"][item["skill"]]
                unit = tag["unit"]
                if not all(tag.get(key, "").strip() for key in ("unit", "domain", "skill", "objective")):
                    raise ValueError(f"Incomplete curriculum metadata for {item['id']}")
                mode = item.get("calculator")
                if subject in CALCULATOR_SUBJECTS or mode is not None:
                    if mode not in CALCULATOR_MODES:
                        raise ValueError(f"Missing or invalid calculator designation for {item['id']}")
                    calculator[mode] += 1
                if subject == "us-history":
                    sources = item.get("sources") or [item.get("source")]
                    if any(not isinstance(url, str) or not url.startswith("https://") for url in sources):
                        raise ValueError(f"Missing historical source for {item['id']}")
                units[unit] += 1
                difficulty[item["difficulty"]] += 1
                if "java" in item:
                    if subject != "computer-science-a":
                        raise ValueError(f"Unexpected Java verification for {item['id']}")
                    kind = verify_java(item, shard["passages"][item["passage"]], args.java_home, java)
                elif "calculation" in item:
                    kind = "exactRational"
                else:
                    kind = "editorialReview"
                verification[kind] += 1
            if set(units) != {str(i) for i in range(1, unit_count + 1)} or set(difficulty) != DIFFICULTIES:
                raise ValueError(f"Missing unit or difficulty coverage for {subject}: {units} / {difficulty}")
            count = len(shard["questions"])
            report["subjects"][subject] = {
                "validated": count, "target": target, "remaining": max(0, target - count),
                "units": dict(units), "difficulty": dict(difficulty), "verification": dict(verification),
                "calculator": dict(calculator),
            }
            resource = {key: shard[key] for key in ("version", "questions", "passages", "exhibits")}
            path = assets / (filename + ".json")
            if args.active:
                if read(path) != resource or manifest["exams"].get(exam) != fragment["exams"][exam]:
                    raise ValueError(f"Active bundle differs from approved AP shard: {exam}")
            else:
                write(path, resource)
        if not args.active:
            manifest["exams"].update(fragment["exams"])
            write(assets / "curriculum.json", manifest)
        shutil.copy(ROOT / "tools/ap/Probe.swift", package / "tools/ValidateQuestionBank/main.swift")
        practice_exams = [*TARGETS, "sat", "psat", "act"] if args.active else list(TARGETS)
        result = subprocess.check_output(
            ["swift", "run", "-c", "release", "--package-path", str(package),
             "--scratch-path", str(build / "ap-swift"), "ValidateQuestionBank", str(scratch), *practice_exams],
            text=True, timeout=180,
        )
        verified = json.loads(result)
        report["sharedValidator"] = {
            "exactDuplicates": verified["catalog"]["exactDuplicates"],
            "unexpectedNearDuplicates": verified["catalog"]["unexpectedNearDuplicates"],
            "legacySATTemplatePairs": verified["catalog"]["legacyTemplatePairs"],
            "offlineSessionResults": verified["offlineSessionResults"],
        }
        report["total"] = sum(entry["validated"] for entry in report["subjects"].values())
        report["target"] = sum(entry["target"] for entry in report["subjects"].values())
        report["remaining"] = report["target"] - report["total"]
        if args.active:
            if fragment != read(AP / "curriculum-ap.json"):
                raise ValueError("AP manifest fragment differs from source shards")
            if args.write_report:
                write(ROOT / "docs/combined-offline-validation.json", report)
            elif report != read(ROOT / "docs/combined-offline-validation.json"):
                raise ValueError("Combined offline report differs from the committed version")
            print(f"Verified {verified['catalog']['total']} bundled questions and {len(practice_exams)} offline exam sessions")
            return
        if args.write_report:
            write(AP / "curriculum-ap.json", fragment)
            write(ROOT / "docs/ap-bank-validation.json", report)
        else:
            if fragment != read(AP / "curriculum-ap.json") or report != read(ROOT / "docs/ap-bank-validation.json"):
                raise ValueError("Generated manifest or report differs from the committed version")
        print(f"Validated {report['total']} AP questions, remaining {report['remaining']}")


if __name__ == "__main__":
    main()
