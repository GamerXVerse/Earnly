#!/usr/bin/env python3
"""Materialize one approved exemplar per family. Swift independently verifies the keys."""

import argparse
import hashlib
import json
from pathlib import Path

BANKS = Path(__file__).resolve().parents[1] / "Earnly" / "ExamBanks"


def parameter(seed, name, minimum, maximum):
    digest = hashlib.sha256(f"{seed}:{name}".encode()).digest()
    return minimum + int.from_bytes(digest[:8], "big") % (maximum - minimum + 1)


def exemplar(exam, family, domain, skill, stem, answers, explanation, calculation):
    section = "Mathematics" if exam == "act" else "Math"
    identifier = f"{exam}-seed-{family}"
    options = [str(answer) for answer in answers]
    if len(set(options)) != 4:
        raise ValueError(f"Degenerate options for {identifier}")
    key = parameter(identifier, "key", 0, len(options) - 1)
    options.insert(key, options.pop(0))
    skill_id = f"{section}-{domain}-{skill}".lower().replace(" ", "-")
    return exam, skill_id, dict(section=section, domain=domain, skill=skill), dict(
        id=identifier, difficulty="intermediate", skill=skill_id, stem=stem,
        options=options, key=key, explanation=explanation, calculation=calculation,
        provenance="deterministicTemplate",
    )


def approved_exemplars():
    seed = "sound-delay-v1"
    distance = parameter(seed, "distance", 4, 8) * 90
    difference = distance // 90
    yield exemplar(
        "sat", "sound-delay", "Algebra", "Linear equations",
        f"Two test carts travel the same {distance}-meter route. One travels at 30 meters per second and the other at 45 meters per second. Both arrive together. How many seconds earlier did the slower cart start?",
        [difference, distance // 45, distance // 30, distance // 30 + distance // 45],
        f"The slower cart travels for {distance // 30} seconds and the faster cart for {distance // 45}. They finish together, so the slower cart starts {difference} seconds earlier.",
        f"{distance} 30 / {distance} 45 / -",
    )

    seed = "group-bias-v1"
    group_count = parameter(seed, "count", 4, 8)
    high = parameter(seed, "high", 11, 15)
    low = high - 4
    correct = (3 * high + low) // 4
    yield exemplar(
        "sat", "group-bias", "Problem-Solving and Data Analysis", "Statistics",
        f"An instrument records {3 * group_count} readings of {high} and {group_count} readings of {low}. An analyst averages the two distinct readings instead of all observations. By how much is the analyst's mean below the correct mean?",
        [correct - (high + low) // 2, high - low, (high + low) // 2 - low, high - low + 1],
        f"The correctly weighted mean is {correct}. Averaging only the two distinct readings gives {(high + low) // 2}, which is 1 lower.",
        f"{3 * group_count} {high} * {group_count} {low} * + {4 * group_count} / {high} {low} + 2 / -",
    )

    seed = "sharing-with-remainder-v1"
    group_count = parameter(seed, "count", 5, 8)
    remainder = parameter(seed, "remainder", 2, 4)
    items = 7 * group_count + remainder
    yield exemplar(
        "psat", "sharing-remainder", "Algebra", "Linear equations",
        f"A classroom has {items} counters. After putting aside {remainder} for a demonstration, the teacher gives 7 counters to each group with none left over. How many groups are there?",
        [group_count, 7 * group_count, group_count + remainder, group_count * 7 + remainder],
        f"After removing {remainder}, there are {7 * group_count} counters for the groups. Giving seven to each produces {group_count} groups.",
        f"{items} {remainder} - 7 /",
    )

    seed = "cycle-offset-v1"
    radius = parameter(seed, "radius", 4, 8)
    fixed = parameter(seed, "fixed", 12, 18)
    yield exemplar(
        "psat", "cycle-offset", "Geometry and Trigonometry", "Circles",
        f"A point on the edge of a horizontal wheel is {fixed} centimeters from a straight wall when the point is closest to the wall. The wheel's radius is {radius} centimeters and its center stays fixed. How far from the wall is the point at its farthest position, in centimeters?",
        [fixed + 2 * radius, fixed + radius, fixed, 2 * fixed + radius],
        f"The nearest and farthest points lie across a diameter. Add twice the radius to {fixed} centimeters.",
        f"{fixed} {radius} 2 * +",
    )

    seed = "frequency-sum-v1"
    first = parameter(seed, "first", 2, 5)
    second = parameter(seed, "second", 6, 9)
    yield exemplar(
        "act", "frequency-sum", "Number and Quantity", "Fraction operations",
        f"A signal is on for {first}/12 of a minute, off for an interval, then on again for {second}/18 of a minute. What fraction of a minute is it on in total?",
        [f"{3 * first + 2 * second}/36", f"{first + second}/30", f"{first * second}/216", f"{2 * first + 3 * second}/36"],
        f"Use denominator 36. The two numerators become {3 * first} and {2 * second}, giving {3 * first + 2 * second}/36.",
        f"{first}/12 {second}/18 +",
    )

    seed = "batch-capacity-v1"
    batches = parameter(seed, "batches", 3, 7)
    yield exemplar(
        "act", "batch-capacity", "Integrating Essential Skills", "Rates and quantities",
        f"A scanner processes {batches * 20 + 7} pages. It files each page in a full set of 20 and stores the remaining pages separately. If each full set needs two labels and the remaining pages need one label in total, how many labels are used?",
        [2 * batches + 1, batches + 1, 2 * batches, 2 * (batches + 1)],
        f"There are {batches} full sets and seven leftover pages. The full sets use {2 * batches} labels, and the leftover pages use one.",
        f"{batches * 20 + 7} 20 / floor 2 * 1 +",
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="Fail if an approved exemplar differs from the bundle")
    check = parser.parse_args().check
    manifest_path = BANKS / "curriculum.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    edited = {}
    for exam, skill_id, skill, question in approved_exemplars():
        bank_path = BANKS / f"{exam}.json"
        if bank_path not in edited:
            edited[bank_path] = json.loads(bank_path.read_text(encoding="utf-8"))
        questions = edited[bank_path]["questions"]
        existing = [item for item in questions if item["id"] == question["id"]]
        skills = manifest["exams"][exam]["skills"]
        if check and (existing != [question] or skills.get(skill_id) != skill):
            parser.exit(1, f"Seeded exemplar out of sync: {question['id']}\n")
        if not check:
            questions[:] = [item for item in questions if item["id"] != question["id"]]
            questions.append(question)
            skills[skill_id] = skill
    if not check:
        edited[manifest_path] = manifest
        for path, document in edited.items():
            path.write_text(json.dumps(document, indent=2, sort_keys=True, ensure_ascii=False) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
