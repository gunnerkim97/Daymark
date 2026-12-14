"""Exercise one-day reflection against disposable workspaces in two time zones."""
from datetime import datetime, time, timedelta
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from zoneinfo import ZoneInfo

from integration import BINARY, command, mcp
from mcp_presets import handshake


SCRIPT = Path(__file__).resolve().parents[2] / "Integrations/daymark-day-review/scripts/review.py"


def helper(*args, day="today", fails=False):
    response = subprocess.run([sys.executable, "-B", str(SCRIPT), "--cli", str(BINARY), "--day", day, *args],
                              stdin=subprocess.DEVNULL, capture_output=True, timeout=20)
    assert b"Private" not in response.stderr + response.stdout
    if fails:
        assert response.returncode != 0 and not response.stdout
        return
    assert response.returncode == 0 and not response.stderr, response.stderr
    return json.loads(response.stdout)


def summary(day, scope, completed, planned, minutes):
    return dict(day=day.isoformat(), scope=scope, completed=completed, stillPlanned=planned,
                recordedFocusMinutes=minutes)


def check_mcp(day, project):
    names = ["daymark_review_days", "daymark_review_estimates", "daymark_task_list"]
    for modern in (False, True):
        with mcp("--tools", ",".join(names)) as pipe:
            handshake(pipe, modern)

            def read(name, **args):
                request = dict(name=name, arguments=dict({"day": day}, **args))
                return pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"]

            day_row, = read(names[0], days=1)["items"]
            assert (day_row["completed"], day_row["remaining"], day_row["focusMinutes"]) == (3, 4, 8)
            assert set(day_row) == {"completed", "focusMinutes", "localDay", "planned", "remaining"}
            earlier, = read(names[0], day="yesterday", days=1)["items"]
            assert (earlier["completed"], earlier["remaining"], earlier["focusMinutes"]) == (0, 1, 13)
            for view in ("missing", "compared"):
                page = read(names[1], project=project, days=1, view=view, limit=3)
                assert page["total"] == 1 and page["items"][0]["project"] == project
                assert page["totals"]["completed"] == 2 and page["totals"]["periodSeconds"] == 480
            plans = read(names[2], project=project, status="open", limit=3)
            assert plans["total"] == 2 and all(row["projectID"] == project for row in plans["items"])


def check(zone, folder):
    tz = ZoneInfo(zone)
    today = datetime.now(tz).date()
    yesterday = today - timedelta(days=1)
    midnight = datetime.combine(today, time.min, tz)
    db = folder / "연습 day.sqlite"
    os.environ.update(TZ=zone, DAYMARK_DATABASE=str(db))
    helper("--workspace", fails=True)
    assert not db.exists()
    assert command("review", "days", "--days", "1")["items"][0]["localDay"] == today.isoformat()
    assert helper("--workspace") == summary(today, "workspace", 0, 0, 0)

    p = command("project", "add", "--name", "Private project")["id"]
    q = command("project", "add", "--name", "Other")["id"]
    group = ("--project", p.lower())

    def add(name, *args):
        return command("task", "add", "--title", name, "--notes", "Private note", "--tags", "Private",
                       "--steps", "Private step", *args)["id"]

    def log(task, duration, end):
        return command("focus", "log", "--task", task, "--minutes", str(duration), "--endedAt", end)["id"]

    prior = add("초판 부수 확인", *group, "--day", "yesterday")
    undated = add("Fix the lettering", *group)
    pending = add("Review\nproof", *group, "--day", "today", "--time", "09:30")
    add("긴" * 130, *group, "--day", "today")
    add("Yesterday's plan", *group, "--day", "yesterday")
    add("Outside selected day", *group, "--day", "tomorrow")
    add("Another project", "--project", q, "--day", "today")
    add("No project", "--day", "today")
    extra = add("Different project", "--project", q)
    log(prior, 13, (midnight - timedelta(hours=12)).isoformat())
    logged = log(pending, 8, midnight.isoformat())
    command("focus", "mark", "--id", logged, "--text", "Private cue")
    for task in [prior, undated, extra]:
        command("task", "complete", "--id", task)

    # Completions use the check-off day. The time log ending at local midnight
    # belongs to the new day, even though the task itself is still open.
    totals = summary(today, "project", 2, 2, 8)
    before = command("task", "list", "--status", "all")
    assert helper(*group) == totals
    assert helper(*group, day="yesterday") == summary(yesterday, "project", 0, 1, 13)
    assert helper("--workspace") == summary(today, "workspace", 3, 4, 8)
    assert helper("--workspace", day="yesterday") == summary(yesterday, "workspace", 0, 1, 13)
    whole = helper("--workspace", "--titles", "8")
    names = whole.pop("untrustedTitles")
    assert whole == summary(today, "workspace", 3, 4, 8)
    assert "Different project" in names["completed"] and "No project" in names["stillPlanned"]
    snap = helper(*group, "--titles", "3", day=today.isoformat())
    titles = snap.pop("untrustedTitles")
    assert snap == totals and set(titles["completed"]) == {"초판 부수 확인", "Fix the lettering"}
    assert titles["stillPlanned"] == ["Review proof", "긴" * 99 + "…"]
    limited = helper(*group, "--titles", "1")
    sample = limited.pop("untrustedTitles")
    assert limited == totals and len(sample["completed"]) == len(sample["stillPlanned"]) == 1
    check_mcp(today.isoformat(), p)
    assert command("task", "list", "--status", "all") == before

    for bad in ("tomorrow", "2025-02-29", "2025-3-2", (today + timedelta(days=1)).isoformat()):
        helper(*group, day=bad, fails=True)
    for args in ((), ("--project", "wrong"), (*group, "--workspace"), (*group, "--titles", "9")):
        helper(*args, fails=True)

    # Reopening and moving a task changes which day or project can show it.
    command("task", "reopen", "--id", prior)
    command("task", "update", "--id", pending, "--project", q)
    assert helper(*group) == summary(today, "project", 1, 1, 0)
    assert helper(*group, day="yesterday") == summary(yesterday, "project", 0, 2, 13)
    assert helper("--project", q) == summary(today, "project", 1, 2, 8)

    # Both copies of 01:30 occur on the same 25-hour day in New York.
    log(prior, 5, "2024-11-03T01:30:00-04:00")
    log(prior, 7, "2024-11-03T01:30:00-05:00")
    assert helper(*group, day="2024-11-03")["recordedFocusMinutes"] == 12


if __name__ == "__main__":
    for name in ("Asia/Seoul", "America/New_York"):
        with tempfile.TemporaryDirectory(prefix="daymark-review-") as scratch:
            check(name, Path(scratch).resolve())
    print("Day review passed date, scope, time, title and privacy checks on CLI and both MCP revisions in two zones.")
