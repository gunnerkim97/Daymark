"""Read-only worker review against synthetic local reports. No models or real hooks."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from uuid import uuid4

from integration import BINARY, command, mcp
from mcp_presets import handshake


SCRIPT = Path(__file__).resolve().parents[2] / "Integrations/daymark-worker-review/scripts/review.py"


def helper(*args, fails=False):
    result = subprocess.run([sys.executable, "-B", str(SCRIPT), "--cli", str(BINARY), *args],
                            stdin=subprocess.DEVNULL, capture_output=True, timeout=20)
    assert b"Private" not in result.stdout + result.stderr
    if fails:
        assert result.returncode != 0 and result.stdout == b""
        return
    assert result.returncode == 0 and result.stderr == b"", result.stderr
    return json.loads(result.stdout)


def verify_monitor(task, report):
    names = ("daymark_worker_list", "daymark_usage_report")
    for modern in (False, True):
        with mcp("--preset", "monitor", "--tools", ",".join(names)) as pipe:
            handshake(pipe, modern)
            catalog = pipe.ask("tools/list", modern=modern)["result"]["tools"]
            assert {tool["name"] for tool in catalog} == set(names)
            assert all(tool["annotations"]["readOnlyHint"] for tool in catalog)

            def read(name, **args):
                call = dict(name=name, arguments=dict(task=task, **args))
                return pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]

            page = read(names[0], active=True, limit=2)
            rows = page["items"]
            assert page["total"] == 5 and page["nextOffset"] == 2
            rows += read(names[0], active=True, offset=page["nextOffset"])["items"]
            sources = [item["source"] for item in rows]
            assert len({s["id"] for s in sources}) == len(sources) == 5
            assert all(s["taskID"] == task and not ({"prompt", "output", "activity"} & set(s)) for s in sources)
            assert sum(s["status"] == "blocked" for s in sources) == report["active"]["blocked"]
            assert "Private title" in str(rows) and "Private question" not in str(rows)
            assert "Private output" not in str(rows) and "Private prompt" not in str(rows)
            totals = read(names[1], days=7)["totals"]
            assert totals["metered"] == totals["priced"] == 2
            assert totals["inputTokens"] + totals["outputTokens"] == report["periodUsage"]["measuredTokens"]


def check(folder):
    database = folder / "합동 검토.sqlite"
    os.environ["DAYMARK_DATABASE"] = str(database)
    helper("--workspace", fails=True)
    assert not database.exists()
    task = command("task", "add", "--title", "Private work")["id"]
    task_args = ("--task", task)
    for flags in ((), ("--workspace", *task_args), (*task_args, "--updates"),
                  (*task_args, "--workers", "9"), (*task_args, "--days", "0"), (*task_args, "--usage-only"),
                  (*task_args, "--days", "1", "--usage-only", "--workers", "2")):
        helper(*flags, fails=True)

    def start(agent, **fields):
        return command("agent", "begin", "--json", "-", stdin=dict(
            title="Private title", agent=agent, task=task, **fields))["id"]

    def progress(uid, status, message, sequence=1, **usage):
        command("agent", "report", "--json", "-", stdin=dict(
            id=uid, sequence=sequence, status=status, summary=message, output="Private output", **usage))

    lead = start("편집자")
    progress(lead, "running", "Private early report", inputTokens=23, outputTokens=3)
    progress(lead, "blocked", "Check the foldout order " + "가" * 270, sequence=2, inputTokens=100,
             outputTokens=10, cachedInputTokens=20, cacheWriteTokens=30, estimatedCostUSD=0)
    direct = start("Layout", questions=True)
    command("question", "ask", "--run", direct, "--sequence", "1", "--message", "Private question?")
    progress(start("Layout"), "blocked", "Check Codex CLI for a permission request")
    progress(start("Background"), "running", "Private ongoing work", inputTokens=17)
    progress(start("Done"), "completed", "Private completed work", inputTokens=0, outputTokens=0,
             estimatedCostUSD=0.25)

    hook = ("agent", "hook", "--provider", "gemini-cli", *task_args)
    event = dict(session_id="Private-session", timestamp="2026-12-14T12:34:56.000Z",
                 hook_event_name="BeforeAgent", prompt="Private prompt")
    command(*hook, stdin=event)
    command(*hook, stdin=dict(event, hook_event_name="Notification", notification_type="ToolPermission",
                             message="Private request", timestamp="2026-12-14T12:34:56.002Z"))
    other = command("agent", "begin", "--title", "Private title", "--agent", "Other")["id"]
    progress(other, "blocked", "Irrelevant request", inputTokens=500, outputTokens=500)
    initial = command("worker", "list")
    report = helper(*task_args, "--days", "7")
    assert report["scope"] == "task" and "untrustedBlockedWorkers" not in report
    assert report["active"] == dict(blocked=4, awaitingWorker=0, running=1, queued=0)
    assert report["suggestedChecks"] == {"Questions": 1, "Gemini CLI": 1, "Agents → Status": 2}
    assert report["activeWorkerUsage"] == dict(runs=5, meteredRuns=1, oneSidedRuns=1, measuredTokens=110,
                                                pricedRuns=1, estimatedUSD=0)
    assert report["periodUsage"] == dict(calendarDays=7, runs=6, meteredRuns=2, measuredTokens=110,
                                         pricedRuns=2, estimatedUSD=0.25)
    assert not any(s in str(report) for s in ("편집자", "Layout", "foldout", task, direct, lead))
    only = helper(*task_args, "--days", "7", "--usage-only")
    assert only == dict(scope="task", periodUsage=report["periodUsage"])
    names = helper(*task_args, "--workers", "8")
    assert "foldout" not in str(names) and "periodUsage" not in names
    assert len(helper(*task_args, "--workers", "1")["untrustedBlockedWorkers"]) == 1
    details = helper(*task_args, "--workers", "8", "--updates")
    workers = details["untrustedBlockedWorkers"]
    assert sorted(row["name"] for row in workers) == ["Gemini CLI", "Layout", "Layout", "편집자"]
    assert all(len(row["reported"]) <= 180 for row in workers)
    assert any(row["reported"].startswith("Check the foldout order") for row in workers)
    assert not any(s in str(details) for s in ("Irrelevant", task, direct, lead))
    assert helper("--workspace")["activeWorkerUsage"]["measuredTokens"] == 1110
    empty = helper("--task", str(uuid4()), "--days", "1")
    assert empty["activeWorkerUsage"]["measuredTokens"] is None and empty["periodUsage"]["estimatedUSD"] is None
    assert empty["activeWorkerUsage"]["runs"] == 0
    verify_monitor(task, report)
    assert initial == command("worker", "list") and command("question", "counts")["waiting"] == 1
    progress(lead, "completed", "Done", sequence=3)
    latest = helper(*task_args, "--workers", "8", "--updates")
    assert latest["active"]["blocked"] == 3 and "foldout" not in str(latest)
    assert latest["activeWorkerUsage"]["measuredTokens"] is None
    assert latest["activeWorkerUsage"]["estimatedUSD"] is None


def page_checks():
    # Stable and drifting offset scans without creating hundreds of real runs.
    spec = importlib.util.spec_from_file_location("local_worker_review", SCRIPT)
    script = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(script)
    rows = [dict(source=dict(status="awaitingWorker", id=str(uuid4()), usage={})) for _ in range(105)]
    rows[0]["source"]["usage"] = dict(inputTokens=0, outputTokens=0, estimatedCostUSD=0)

    def pages(group, action, active, limit, offset):
        assert group == "worker" and action == "list" and active
        chunk = rows[offset:offset + limit]
        value = dict(total=len(rows), items=chunk)
        if len(chunk) + offset < len(rows):
            value["nextOffset"] = offset + len(chunk)
        return value

    report = script.review(pages, None, 1, True, None)
    assert report["active"]["awaitingWorker"] == 105 and report["active"]["blocked"] == 0
    assert report["untrustedBlockedWorkers"] == [] and report["suggestedChecks"] == {}
    assert report["activeWorkerUsage"]["measuredTokens"] == 0 and report["activeWorkerUsage"]["meteredRuns"] == 1
    def usage_call(group, action, days):
        assert (group, action, days) == ("usage", "report", 1)
        return dict(totals=dict(runs=2, metered=1, priced=0, inputTokens=10, outputTokens=0, estimatedCostUSD=0))

    only = script.review(usage_call, None, None, False, 1, True)
    assert only["periodUsage"]["measuredTokens"] == 10 and only["periodUsage"]["estimatedUSD"] is None
    rows[-1] = rows[0]
    try:
        script.review(pages, None, 1, True, None)
    except ValueError:
        return
    raise AssertionError("A repeated run should stop the report.")


if __name__ == "__main__":
    page_checks()
    with tempfile.TemporaryDirectory(prefix="daymark-worker-review-") as folder:
        check(Path(folder).resolve())
    print("Worker review passed scope, blocked hints, missing usage, private text and both Monitor MCP revisions.")
