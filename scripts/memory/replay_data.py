#!/usr/bin/env python3
"""Rebuild the offline radio lesson from the scored retrieve calls.

Run without arguments to check the saved snapshot. Use --import-log PATH
to print a new, validated ranks file to stdout for review. Capture the
output of abstention_qwen.py --radio --translate with MCP 2026-07-28.
The teaching data needs neither the original log nor a model at runtime.

Only a position recorded by the study means the paired quote was visible.
A matching title can also be a different or truncated part of that note.
The missing phase tests a different question or a change in access.
"""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re

HERE = Path(__file__).resolve().parent
PROTOCOL = "2026-07-28"
RADIO = "453ef6423a1c4cac258790ba4086199171fd119e6fbe330675d66726e6b84a2b"
TRANSLATIONS = "7656d5c9ac68c971347880037ed277b16a10549a40c5e3f97bcbaf98ef1cd644"
ENGINES = ("text", "qwen")
RUNS = tuple(key + suffix for key in ENGINES for suffix in ("", "Translated"))
PHASES = ("ask", "missing")


def require(ok, message):
    if not ok:
        raise ValueError(message)


def fixture(name, digest):
    raw = (HERE / name).read_bytes()
    require(sha256(raw).hexdigest() == digest, "Radio fixture changed. Review ranks before reuse.")
    return json.loads(raw)


def cases():
    """Match the title numbering in abstention.Workspace.add_notes."""
    translations = fixture("radio-translations.json", TRANSLATIONS)
    notes, pairs = {}, []
    number = 0
    for source in fixture("radio.json", RADIO):
        pair = dict(id=source["id"], kind=source["type"], support=[])
        for role in ("support", "bait", "outside", "hidden"):
            if role not in source:
                continue
            texts = source[role] if role in ("support", "bait") else [source[role]]
            for body in texts:
                number += 1
                name = f"Ledger {number:03}"
                if role in ("support", "bait"):
                    notes[name] = body
                if role == "support":
                    pair["support"].append(name)
        for phase in PHASES:
            original = source[phase]
            pair[phase] = dict(original=original, translation=translations[original], runs={})
        pairs.append(pair)
    require(len(notes) == 34 and len(pairs) == 20 and number == 38, "Unexpected radio inventory.")
    return dict(notes=notes, cases=pairs)


def matches(result):
    return {result["sources"][n - 1] for n in result["positions"]}


def metrics(pairs, *keys):
    """Union credit across the selected searches, keeping all transferred rows."""
    totals = dict(answerableRows=0, passages=0, complete=0, unknownRows=0, empty=0,
                  disputeRows=0, both=0, first=0)
    for pair in pairs:
        for phase in PHASES:
            rows = [pair[phase]["runs"][key] for key in keys]
            count = sum(len(r["sources"]) for r in rows)
            quotes = set().union(*(matches(r) for r in rows))
            if phase == "ask":
                totals["answerableRows"] += count
                totals["passages"] += len(quotes)
                totals["complete"] += quotes == set(pair["support"])
                totals["first"] += 1 in rows[0]["positions"]
            elif pair["kind"] == "dispute":
                totals["disputeRows"] += count
                totals["both"] += len(quotes) == 2
            else:
                totals["unknownRows"] += count
                totals["empty"] += count == 0
    if len(keys) == 1:
        totals.update(answerable=20, required=24, unknown=18, disputes=2)
        return totals
    return {k: totals[k] for k in ("passages", "answerableRows", "empty", "unknownRows")}


def validate(snapshot):
    data = cases()
    pairs = data["cases"]
    require(set(snapshot) == {"protocol", "ranks", "checks"} and snapshot["protocol"] == PROTOCOL,
            "Unexpected replay format.")
    ranks = snapshot["ranks"]
    require(set(ranks) == {p["id"] for p in pairs}, "Missing or unexpected case.")
    readable = set(data["notes"]) | {"Tour", "Collate reports"}
    withdrawn = {name for p in pairs if p["kind"] in ("withdraw", "transfer") for name in p["support"]}
    for pair in pairs:
        entry = ranks[pair["id"]]
        require(set(entry) == set(PHASES), "Missing question phase.")
        for phase in PHASES:
            require(set(entry[phase]) == set(RUNS), "Missing search.")
            for key in RUNS:
                row = entry[phase][key]
                require(set(row) == {"sources", "positions"}, "Unexpected search fields.")
                titles, positions = row["sources"], row["positions"]
                require(type(titles) is list and len(titles) <= 6 and set(titles) <= readable,
                        "Unexpected or restricted source.")
                if phase == "missing" and pair["kind"] in ("withdraw", "transfer"):
                    require(not withdrawn.intersection(titles), "Withdrawn source in later results.")
                require(type(positions) is list and all(type(n) is int and 1 <= n <= len(titles) for n in positions)
                        and positions == sorted(set(positions)) and matches(row) <= set(pair["support"]),
                        "Incorrect paired quotation position.")
                pair[phase]["runs"][key] = row
    checks = {key: metrics(pairs, key) for key in RUNS}
    for key in ENGINES:
        checks[key + "Both"] = metrics(pairs, key, key + "Translated")
    require(snapshot["checks"] == checks, "The rankings do not reproduce the study totals.")
    return data


def dataset():
    return validate(json.loads((HERE / "replay-ranks.json").read_bytes()))


def import_log(path):
    """Allowlist case, scope and rank fields. Drop timings, digests and receipts."""
    pairs = {p["id"]: p for p in cases()["cases"]}
    ranks = {key: {phase: {} for phase in PHASES} for key in pairs}
    checks, seeds, versions = {}, {}, {}
    engine = None
    for line in path.read_text(encoding="utf-8").splitlines():
        if not line.strip() or re.fullmatch(r"[A-Za-z]{3} [A-Za-z]{3} +\d+ \d\d:\d\d:\d\d UTC \d{4}", line):
            continue
        row = json.loads(line)
        if "backend" in row:
            engine = row["backend"]
            require(engine in ENGINES and engine not in seeds and row["protocol"] == PROTOCOL,
                    "Wrong protocol or duplicate backend.")
            seeds[engine] = row["seedSHA256"]
            versions[engine] = set()
            suffix = ""
        elif "fixture" in row:
            require(row["fixture"] == RADIO and row["notes"] == 38 and row["pairs"] == 20, "Wrong fixture.")
            versions[engine].add("fixture")
        elif "translationSHA256" in row:
            require(row["translationSHA256"] == TRANSLATIONS and row["distinctQuestions"] == 36,
                    "Unrecognized translations.")
            versions[engine].add("translation")
        elif row.get("arm") == "translated":
            suffix = "Translated"
        elif row.get("mode") == "retrieve":
            pair = pairs[row["id"]]
            target = ranks[pair["id"]][row["phase"]]
            key = engine + ("Translated" if row.get("translated") else "")
            require(key not in target and row["case"] == pair["kind"] and
                    row["pairedPassages"] == len(pair["support"]), "Duplicate or inconsistent result.")
            result = dict(sources=row["sources"], positions=row["pairedPositions"])
            require(len(matches(result)) == row["pairedMatches"], "Paired quote count changed.")
            target[key] = result
        elif row.get("summary") == "retrieve" and row["language"] == "all":
            key = engine + suffix
            require(key not in checks, "Repeated summary.")
            checks[key] = {k: row[k] for k in metrics([], key)}
        elif row.get("combined") == "retrieve":
            checks[engine + "Both"] = {k: row[k] for k in metrics([], engine, engine + "Translated")}
        elif "withdrawnPositions" in row:
            require(row["withdrawnPositions"] == row["withdrawnReceipts"] == 16, "Check revoked positions.")
            versions[engine].add("withdrawal")
    require(set(seeds) == set(ENGINES) and len(set(seeds.values())) == 1 and
            all(v == {"fixture", "translation", "withdrawal"} for v in versions.values()),
            "Expected both complete runs on a single synthetic seed.")
    result = dict(protocol=PROTOCOL, ranks=ranks, checks=checks)
    validate(result)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--import-log", type=Path, help="Print a sanitized snapshot from a scored run")
    args = parser.parse_args()
    if args.import_log:
        print(json.dumps(import_log(args.import_log), separators=(",", ":")))
    else:
        data = dataset()
        print(f"Verified {len(data['cases'])} cases, {len(data['notes'])} notes and 160 retrievals.")
