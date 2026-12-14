#!/usr/bin/env python3
"""Plan a batch within declared worker and memory limits. Never starts a job."""
import argparse
import json
import os
from pathlib import Path
import sys
import unicodedata
from uuid import UUID

from frontier import frontier
from solver import solve

MAX_MIB = 16_777_216
MAX_MINUTES = 525_600
MAX_INPUT = 262_144
EXAMPLE = [
    dict(id="A", title="Build the Mac app", minutes=24, memoryMiB=8192, after=[]),
    dict(id="B", title="Index the local notes", minutes=17, memoryMiB=6144, after=[]),
    dict(id="C", title="Check Korean titles", minutes=9, memoryMiB=4096, after=[]),
    dict(id="D", title="Prepare the guide", minutes=11, memoryMiB=3072, after=["C"]),
    dict(id="E", title="Test project retrieval", minutes=8, memoryMiB=4096, after=["A", "B"]),
    dict(id="F", title="Verify the release", minutes=6, memoryMiB=2048, after=["D", "E"]),
]


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError("Use each JSON field only once.")
    return result


def valid_text(text, maximum):
    return (isinstance(text, str) and 0 < len(text) <= maximum and text.strip() == text and
            not any(unicodedata.category(char) in {"Cc", "Cf", "Cs", "Zl", "Zp"} for char in text))


def clean(jobs, titles):
    if not isinstance(jobs, list) or not 1 <= len(jobs) <= 50:
        raise ValueError("Supply a JSON array of 1 to 50 jobs.")
    safe = []
    for n, job in enumerate(jobs, 1):
        if not isinstance(job, dict) or set(job) - {"id", "minutes", "memoryMiB", "after", "title"}:
            raise ValueError(f"Check the field names for row {n}.")
        if not valid_text(job.get("id"), 64):
            raise ValueError(f"Use a short, visible ID for row {n}.")
        for key, maximum in [("minutes", MAX_MINUTES), ("memoryMiB", MAX_MIB)]:
            if type(job.get(key)) is not int or not 1 <= job[key] <= maximum:
                raise ValueError(f"Supply {key} between 1 and {maximum} for row {n}.")
        links = job.get("after", [])
        if not isinstance(links, list) or len(links) >= len(jobs) or any(not valid_text(i, 64) for i in links):
            raise ValueError(f"Supply predecessor IDs in an array for row {n}.")
        item = {key: job[key] for key in ("id", "minutes", "memoryMiB")}
        item["after"] = links
        if titles and "title" in job:
            if not valid_text(job["title"], 256):
                raise ValueError(f"Use a single visible title up to 256 characters for row {n}.")
            item["title"] = job["title"]
        safe.append(item)
    return safe


def read(args):
    if args.example:
        return clean(EXAMPLE, True)
    if args.stdin:
        data = sys.stdin.buffer.read(MAX_INPUT + 1)
        if len(data) > MAX_INPUT:
            raise ValueError("Use at most 256 KiB for the batch.")
        try:
            jobs = json.loads(data.decode("utf-8"), object_pairs_hook=unique)
        except (UnicodeError, json.JSONDecodeError, RecursionError):
            raise ValueError("Use a UTF-8 JSON array of jobs.") from None
        return clean(jobs, args.titles)
    from task_inputs import load_project
    return clean(load_project(args.cli, str(args.project), args.each_mib, include_titles=args.titles), args.titles)


def plan(jobs, slots, budget, *, exact=True):
    if type(slots) is not int or not 1 <= slots <= 32:
        raise ValueError("Choose 1 to 32 simultaneous workers.")
    if type(budget) is not int or not 1 <= budget <= MAX_MIB:
        raise ValueError(f"Choose a memory budget between 1 and {MAX_MIB} MiB.")
    result = solve(jobs, slots, budget, exact=exact)
    return dict(slots=slots, memoryMiB=budget, **result)


def alternatives(jobs, first):
    n, mem = first["slots"], first["memoryMiB"]
    maximum = max(job["memoryMiB"] for job in jobs)
    options = [(n, mem), (max(1, n - 1), mem), (min(32, n + 1), mem),
               (n, max(maximum, mem * 3 // 4)), (n, min(MAX_MIB, mem + max(1, mem // 2)))]
    plans = [first]
    for slots, budget in dict.fromkeys(options):
        if (slots, budget) != (n, mem):
            plans.append(plan(jobs, slots, budget))
    # A larger allowance should never look slower just because a greedy
    # order changed. Any shorter schedule that already fits is feasible.
    compared = []
    for original in plans:
        option = original.copy()
        fits = [p for p in plans if p["peakMiB"] <= option["memoryMiB"] and
                max(row["lane"] for row in p["schedule"]) <= option["slots"]]
        best = min(fits, key=lambda p: p["duration"])
        if best["duration"] < option["duration"]:
            option.update(duration=best["duration"], peakMiB=best["peakMiB"],
                          schedule=best["schedule"], optimal=best["duration"] == option["lowerBound"])
        compared.append(option)
    return compared


def save(path, data):
    if path.suffix.lower() != ".html":
        raise ValueError("Choose a new .html file in a private folder.")
    template = Path(__file__).with_name("capacity.html").read_text(encoding="utf-8")
    raw = json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    # No data can close the inert script element, even in a task title.
    raw = raw.replace("&", r"\u0026").replace("<", r"\u003c").replace(">", r"\u003e")
    contents = template.replace("__DATA__", raw)
    with open(path, "x", encoding="utf-8", opener=lambda name, flags: os.open(name, flags, 0o600)) as report:
        report.write(contents)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--example", action="store_true", help="Six disposable jobs with no workspace access")
    source.add_argument("--stdin", action="store_true", help="Read a JSON array of jobs from stdin")
    source.add_argument("--project", type=UUID, help="Open tasks from a single approved Daymark project")
    parser.add_argument("--cli", type=Path, default=Path("/Applications/Daymark.app/Contents/MacOS/daymarkctl"))
    parser.add_argument("--each-mib", type=int, help="Estimated MiB per open task, required with --project")
    parser.add_argument("--slots", type=int, required=True, help="Number of simultaneous workers, 1 to 32")
    parser.add_argument("--memory-mib", type=int, required=True, help="Total MiB allocated to this batch")
    parser.add_argument("--finish-by", type=int, metavar="MINUTES",
                        help="Find the smallest memory budget for a target finish with up to 8 jobs")
    parser.add_argument("--titles", action="store_true", help="Include untrusted task titles in the result")
    parser.add_argument("--html", type=Path, help="Save a separate, interactive, private .html file with alternatives")
    args = parser.parse_args()
    if args.project and (args.each_mib is None or not 1 <= args.each_mib <= MAX_MIB):
        parser.error("Supply --each-mib with an explicit positive estimate per task.")
    if not args.project and args.each_mib is not None:
        parser.error("--each-mib applies only to --project.")
    try:
        jobs = read(args)
        plans = alternatives(jobs, plan(jobs, args.slots, args.memory_mib))
        result = dict(jobs=jobs, **plans[0])
        if args.finish_by is not None:
            if len(jobs) > 8:
                raise ValueError("Use up to eight jobs for an exact finish target.")
            if not 1 <= args.finish_by <= 50 * MAX_MINUTES:
                raise ValueError("Use a positive target up to 26,280,000 minutes.")
        points = frontier(jobs, args.slots) if args.html or args.finish_by is not None else []
        if args.finish_by is not None:
            match = next((row for row in points if row["duration"] <= args.finish_by), None)
            result["target"] = dict(minutes=args.finish_by, minimum=match,
                                    fastest=points[-1]["duration"],
                                    fits=bool(match and match["memoryMiB"] <= args.memory_mib))
        if args.html:
            save(args.html, dict(jobs=jobs, plans=plans, example=args.example,
                                 thresholds=points, finishBy=args.finish_by))
        print(json.dumps(result, ensure_ascii=False, separators=(",", ":")))
    except FileExistsError:
        parser.exit(1, "Choose a new report name. The existing file is unchanged.\n")
    except ValueError as error:
        parser.exit(1, f"{error}\n")
    except (OSError, KeyError, TypeError):
        parser.exit(1, "Could not read the task estimates or create the report. Check the local paths.\n")


if __name__ == "__main__":
    main()
