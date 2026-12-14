#!/usr/bin/env python3
"""Review active Daymark workers in one task or the whole workspace.

Counts are the default. Names and status excerpts are opt-in and untrusted.
An optional usage report covers attempts created in a calendar-day window.
"""
import argparse
import json
import math
import os
from pathlib import Path
import subprocess
from uuid import UUID


def check(condition):
    if not condition:
        raise ValueError("Incomplete or changed worker data")


def count(value):
    check(type(value) is int and value >= 0)
    return value


def price(value):
    check(type(value) in (float, int) and math.isfinite(value) and value >= 0)
    return value


def read_workers(call, scope):
    # Offset paging can drift while workers post reports. Refuse inconsistent
    # results, including a reordered run appearing on two different pages.
    page_size = 100

    def scan():
        found = {}
        total = None
        while True:
            page = call("worker", "list", active=True, limit=page_size, offset=len(found), **scope)
            if total is None:
                total = count(page["total"])
            check(total == page["total"] and len(page["items"]) == min(page_size, total - len(found)))
            for row in page["items"]:
                source = row["source"]
                key = UUID(source["id"])
                check(key not in found and source["status"] in ("blocked", "queued", "running", "awaitingWorker"))
                check(not scope or source["taskID"] == scope["task"])
                found[key] = source
            if len(found) == total:
                check("nextOffset" not in page)
                return found
            check(page["nextOffset"] == len(found))

    active = scan()
    if len(active) > page_size:
        check(active == scan())
    return list(active.values())


def usage(runs, metered, priced, tokens, usd):
    check(count(metered) <= count(runs) and count(priced) <= runs)
    check(metered or tokens == 0)
    check(priced or usd == 0)
    return dict(runs=runs, meteredRuns=metered, measuredTokens=tokens if metered else None,
                pricedRuns=priced, estimatedUSD=usd if priced else None)


def active_usage(workers):
    metered = priced = tokens = partial = 0
    dollars = []
    for worker in workers:
        values = worker["usage"]
        supplied = [count(values[key]) for key in ("inputTokens", "outputTokens") if key in values]
        if len(supplied) == 2:
            tokens += sum(supplied)
            metered += 1
        elif supplied:
            partial += 1
        if "estimatedCostUSD" in values:
            dollars.append(price(values["estimatedCostUSD"]))
            priced += 1
    result = usage(len(workers), metered, priced, tokens, math.fsum(dollars))
    result["oneSidedRuns"] = partial
    return result


def suggested_check(source):
    # A fixed label is only a routing hint. An external source can report the
    # same wording, so this cannot verify a live permission prompt or question.
    if source["provider"] == "external":
        message = source["summary"]
        if source.get("acceptsQuestions") is True and message == "Waiting for your reply in Questions":
            return "Questions"
        for name in ("Codex CLI", "Gemini CLI", "Claude Code"):
            if source["agent"] == name and message == f"Check {name} for a permission request":
                return name
    return "Agents → Status"


def excerpt(value, limit):
    text = " ".join(value.split())
    return text if len(text) <= limit else text[:limit - 1] + "…"


def period_usage(call, scope, days):
    report = call("usage", "report", days=days, **scope)
    totals = report["totals"]
    if scope:
        check(set(report["byTask"]) == ({scope["task"]} if totals["runs"] else set()))
    counts = usage(totals["runs"], totals["metered"], totals["priced"],
                   count(totals["inputTokens"]) + count(totals["outputTokens"]),
                   price(totals["estimatedCostUSD"]))
    return dict(calendarDays=days, **counts)


def review(call, task, workers, updates, days, usage_only=False):
    scope = {"task": str(task).upper()} if task else {}
    result = dict(scope="task" if task else "workspace")
    if days:
        result["periodUsage"] = period_usage(call, scope, days)
    if usage_only:
        return result
    active = read_workers(call, scope)
    blocked = [row for row in active if row["status"] == "blocked"]
    locations = {}
    for row in blocked:
        hint = suggested_check(row)
        locations[hint] = locations.get(hint, 0) + 1
    result["active"] = {key: sum(row["status"] == key for row in active)
                        for key in ("blocked", "awaitingWorker", "running", "queued")}
    result["suggestedChecks"] = locations
    result["activeWorkerUsage"] = active_usage(active)
    if workers:
        details = []
        for row in sorted(blocked, key=lambda item: (item["updatedAt"], item["id"]))[:workers]:
            name = row.get("teamMemberName") or row["agent"]
            entry = dict(name=excerpt(name, 64), lastUpdate=row["updatedAt"], check=suggested_check(row))
            if updates:
                entry["reported"] = excerpt(row["summary"], 180)
            details.append(entry)
        result["untrustedBlockedWorkers"] = details
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--cli", type=Path, default=Path("/Applications/Daymark.app/Contents/MacOS/daymarkctl"))
    scope = parser.add_mutually_exclusive_group(required=True)
    scope.add_argument("--task", type=UUID)
    scope.add_argument("--workspace", action="store_true", help="Include all tasks and unassigned runs")
    parser.add_argument("--workers", type=int, choices=range(1, 9), help="Show up to N blocked worker names")
    parser.add_argument("--updates", action="store_true", help="Include brief blocked reports with --workers")
    parser.add_argument("--days", type=int, help="Add usage for 1–3660 local calendar days through today")
    parser.add_argument("--usage-only", action="store_true", help="With --days, skip worker metadata and summaries")
    args = parser.parse_args()
    if args.usage_only and (not args.days or args.workers or args.updates):
        parser.error("Use --usage-only with --days and omit worker details.")
    if args.updates and not args.workers:
        parser.error("Choose how many blocked workers to include with --workers.")
    if args.days is not None and not 1 <= args.days <= 3660:
        parser.error("Choose 1 through 3660 days.")
    cli = args.cli.expanduser().resolve()
    if cli.name != "daymarkctl" or not cli.is_file() or not os.access(cli, os.X_OK):
        parser.error("Supply --cli with the path to a trusted daymarkctl executable.")
    default = Path.home() / "Library/Application Support/Daymark/Daymark.sqlite"
    workspace = Path(os.environ.get("DAYMARK_DATABASE", str(default)))
    if not workspace.is_absolute() or not workspace.is_file():
        parser.error("Choose an existing Daymark workspace.")

    def call(group, action, **fields):
        response = subprocess.run([str(cli), group, action, "--json", "-"], input=json.dumps(fields).encode(),
                                  env=dict(os.environ, DAYMARK_DATABASE=str(workspace)),
                                  capture_output=True, timeout=30)
        check(response.returncode == 0)
        return json.loads(response.stdout)

    try:
        result = review(call, args.task, args.workers, args.updates, args.days, args.usage_only)
    except (KeyError, ValueError, TypeError, AttributeError, OverflowError, OSError, subprocess.TimeoutExpired):
        parser.exit(1, "No review returned. Check Daymark, the selected scope and whether workers changed.\n")
    print(json.dumps(result, ensure_ascii=False, separators=(",", ":")))


if __name__ == "__main__":
    main()
