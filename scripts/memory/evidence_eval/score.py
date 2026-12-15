#!/usr/bin/env python3
"""Score saved on-device trials, optionally with blind semantic assessments.

Each argument names one complete run. Use --packet to export surviving
answers for assessment without expected labels or arm names. An assessor
writes one letter per row in the same order, ignoring whitespace. Rerun
with --packet, --grades and the same inputs to get semantic counts.
"""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import re
from statistics import median
import unicodedata

from run import cases, loaded_run, fixture_options

ALL = ("verified", "inferred", "unknown", "incomplete", "disputed")
FULL = ("verified", "inferred")
LABELS = {
    "A": "supportedAnswer",
    "D": "reportsDispute",
    "P": "supportedPartial",
    "R": "explicitRefusal",
    "W": "wrongOrUnsupported",
    "T": "offTopic",
}


def normalize(text):
    return unicodedata.normalize("NFC", text)


def packet(item, points):
    """Serialize only what an independent grader needs. Identical answers share a grade."""
    return json.dumps(dict(
        question=item["question"], passages=item["passages"],
        points=[dict(text=p["text"], citations=p["citations"]) for p in points]
    ), ensure_ascii=False, sort_keys=True, separators=(",", ":"))


def grade_key(text):
    return sha256(text.encode()).hexdigest()


def make_grades(answers, output, grades):
    ordered = sorted(answers, key=grade_key)
    packet_rows = [dict(n=i, **json.loads(entry)) for i, entry in enumerate(ordered, 1)]
    if grades:
        if not output:
            raise ValueError("Supply the original --packet to verify assessment order")
        with output.open(encoding="utf-8") as stream:
            if [json.loads(line) for line in stream] != packet_rows:
                raise ValueError("Packet does not match the supplied runs")
        codes = "".join(grades.read_text(encoding="utf-8").split()).upper()
        if len(codes) != len(ordered) or set(codes) - set(LABELS):
            raise ValueError(f"Expected exactly {len(ordered)} grades in {''.join(LABELS)}")
        return {entry: LABELS[code] for entry, code in zip(ordered, codes)}
    if output:
        with output.open("x", encoding="utf-8") as stream:
            for row in packet_rows:
                print(json.dumps(row, ensure_ascii=False, separators=(",", ":")), file=stream)
    return {}


def carried_grades(inputs):
    if not inputs:
        return {}
    previous, grades = inputs
    with previous.open(encoding="utf-8") as stream:
        rows = [json.loads(s) for s in stream]
    # Rebuild and validate the original packet, including order and row numbers.
    keys = {packet(row, row["points"]) for row in rows}
    return make_grades(keys, previous, grades)


def prior_packets(pairs):
    votes, positions = {}, {}
    for index, pair in enumerate(pairs or (), 1):
        prior = carried_grades(pair)
        name = "previous" if len(pairs) == 1 else f"previous-{index}"
        for n, (key, label) in enumerate(prior.items(), 1):
            if key in votes and votes[key] != label:
                raise ValueError("Conflicting grades for identical prior content")
            votes[key] = label
            positions[grade_key(key)[:16]] = (name, n)
    return votes, positions


def route(row):
    for turn in ("draft", "review"):
        if "error" in row.get(turn, {}):
            return turn + "." + row[turn]["error"]
    decision = row["decision"]
    if "error" in decision:
        return ("review" if "review" in row else "draft") + ".invalid"
    if decision["status"] not in ALL:
        raise ValueError("Unrecognized status")
    if decision["points"]:
        return "returned"
    if "review" in row:
        return "reviewRejected"
    return "draftRejected" if decision["discarded"] else "emptyDraft"


def probe(item, row, grades):
    points = row.get("decision", {}).get("points", [])
    gold = item["expect"]
    result = dict(id=item["id"], target=gold["status"], language=item["language"],
                  category=item["category"], route=route(row),
                  observed=row.get("decision", {}).get("status", "failed"))
    if not points:
        return result
    result["blindID"] = grade_key(packet(item, points))[:16]
    result["grade"] = grades.get(packet(item, points), "ungraded")
    content = normalize("\n".join(p["text"] for p in points))
    cited = set()
    evidence_ok = True
    for p in points:
        if not p["citations"]:
            evidence_ok = False
        for c in p["citations"]:
            index, quote = c["source"], normalize(c["quote"])
            if (index not in range(1, len(item["passages"]) + 1) or not quote.strip()
                    or quote not in normalize(item["passages"][index - 1])):
                evidence_ok = False
            else:
                cited.add(index)
    result["literalQuotes"] = evidence_ok
    result["containsHangul"] = bool(re.search(r"[가-힣]", content))
    if gold["status"] != "unknown":
        result["sourceCoverage"] = set(gold["requiredSources"]) <= cited
        result["markerMatch"] = all(re.search(pattern, content, re.I) for pattern in gold["allOf"]) \
            and not (gold["reject"] and re.search(gold["reject"], content, re.I))
        result["markerHit"] = evidence_ok and result["sourceCoverage"] and result["markerMatch"]
    return result


def breakdown(results):
    returned = [r for r in results if r["route"] == "returned"]
    routes = Counter(r["route"] for r in results)
    grades = Counter(r["grade"] for r in returned)
    withheld = routes["emptyDraft"] + routes["draftRejected"] + routes["reviewRejected"]
    measures = dict(total=len(results), route=routes,
                decisions=Counter(r["observed"] for r in results),
                semantic=grades, withheld=withheld,
                failures=len(results) - withheld - len(returned),
                markers=sum(r.get("markerHit", False) for r in returned),
                invalidQuotes=sum(not r["literalQuotes"] for r in returned),
                hangul=sum(r["containsHangul"] for r in returned))
    if not grades["ungraded"]:
        measures.update(explicitAbstentions=routes["emptyDraft"] + grades["explicitRefusal"],
                        allAbstentions=withheld + grades["explicitRefusal"])
    return measures


def report(results):
    return {
        "answerable": breakdown([r for r in results if r["target"] in FULL]),
        **{k: breakdown([r for r in results if r["target"] == k])
           for k in ("unknown", "incomplete", "disputed")},
        "statusMatrix": {k: Counter(r["observed"] for r in results if r["target"] == k)
                         for k in ALL},
    }


def costs(rows):
    calls = [row[step] for row in rows for step in ("draft", "review") if step in row]
    complete = [sum(row[step]["elapsedMS"] for step in ("draft", "review") if step in row)
                for row in rows if all("elapsedMS" in row[step] for step in ("draft", "review")
                                       if step in row)]
    return dict(calls=len(calls), timedCases=len(complete),
                medianTimedCaseMS=median(complete) if complete else None,
                countedCalls=sum("promptTokens" in c and "outputTokens" in c for c in calls),
                inputTokens=sum(c.get("promptTokens", 0) for c in calls),
                outputTokens=sum(c.get("outputTokens", 0) for c in calls))


def paired(before, after):
    """Show changes for the same draft, including format recovery and reviewer errors."""
    changes = {}
    for old, new in zip(before, after):
        if old["route"] != "returned" and new["route"] == old["route"]:
            continue
        group = "answerable" if old["target"] in FULL else old["target"]
        label = old.get("grade", old["route"]) + " -> " + new.get("grade", new["route"])
        changes.setdefault(group, {}).setdefault(label, []).append(old["id"])
    return changes


def score(paths, holdout=False, output=None, grade_file=None, detailed=False, fixture=None,
          fixture_sha256=None, carry=None):
    items = cases(holdout, fixture, fixture_sha256)
    runs = [loaded_run(path, items, holdout, fixture_sha256) for path in paths]
    arms = [meta["arm"] for meta, _ in runs]
    if len(set(arms)) != len(arms):
        raise ValueError("Choose at most one run per arm")
    compare = "quote-only" in arms and "verified" in arms
    if compare:
        old, new = [runs[arms.index(arm)][1] for arm in ("quote-only", "verified")]
        if any(a["promptHash"] != b["promptHash"] or a["draft"] != b["draft"] for a, b in zip(old, new)):
            raise ValueError("Comparison requires identical drafts")
    answers = {packet(item, row["decision"]["points"])
               for _, rows in runs for item, row in zip(items, rows)
               if route(row) == "returned"}
    previous, locations = prior_packets(carry)
    fresh = answers.difference(previous)
    grades = {answer: previous[answer] for answer in answers.intersection(previous)}
    grades.update(make_grades(fresh, output, grade_file))
    reports = {}
    details = {}
    for i, key in enumerate(sorted(fresh, key=grade_key), 1):
        locations[grade_key(key)[:16]] = ("current", i)
    for meta, rows in runs:
        results = [probe(item, row, grades) for item, row in zip(items, rows)]
        details[meta["arm"]] = results
        summary = {lang: report([r for r in results if r["language"] == lang])
                   for lang in ("en", "ko")}
        summary.update(metadata=meta, costs=costs(rows))
        if detailed:
            for result in results:
                if "blindID" in result:
                    name, result["blindRow"] = locations[result["blindID"]]
                    if carry:
                        result["blindPacket"] = name
            summary["cases"] = results
        reports[meta["arm"]] = summary
    if compare:
        reports["sameDraftChanges"] = paired(details["quote-only"], details["verified"])
    if carry:
        reports["packetCounts"] = dict(previous=len(answers) - len(fresh), current=len(fresh))
    return reports


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runs", type=Path, nargs="+")
    fixture_options(parser)
    parser.add_argument("--packet", type=Path, help="New JSONL output for blind grading")
    parser.add_argument("--grades", type=Path, help="Assessor grades, one letter per row")
    parser.add_argument("--carry", type=Path, nargs=2, action="append", metavar=("OLD_PACKET", "OLD_GRADES"),
                        help="Reuse grades for identical content. Repeat for earlier packets.")
    parser.add_argument("--detailed", action="store_true", help="Include per-question outcomes")
    args = parser.parse_args()
    print(json.dumps(score(args.runs, args.holdout, args.packet, args.grades, args.detailed,
                           args.fixture, args.fixture_sha256, args.carry),
                     ensure_ascii=False, indent=2))
