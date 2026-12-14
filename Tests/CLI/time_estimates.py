"""Exercise manual work entries against a fresh workspace and both MCP revisions."""
from datetime import datetime, timedelta, timezone
import os
import pathlib
import tempfile
import uuid
from integration import command, LEGACY, mcp


def check():
    now = datetime.now(timezone.utc).replace(microsecond=0)
    recent = (now - timedelta(days=1)).isoformat()
    earlier = (now - timedelta(days=14)).isoformat()
    project = command("project", "add", "--name", "Studio")
    task = command("task", "add", "--title", "Check proofs", "--project", project["id"], "--duration", "40")
    other = command("task", "add", "--title", "전시 소개")
    command("task", "complete", "--id", task["id"])
    command("task", "complete", "--id", other["id"])
    assert command("review", "estimates")["total"] == 0
    assert command("review", "estimates", "--view", "missing")["total"] == 2
    args = dict(task=task["id"], minutes=20, endedAt=recent)
    for change in [dict(task=str(uuid.uuid4())), dict(minutes=0), dict(minutes=481), dict(minutes=True),
                   dict(endedAt="2025-02-29T00:01:00Z"), dict(endedAt="2025-02-12T00:00:00"),
                   dict(endedAt=(now + timedelta(days=1)).isoformat())]:
        command("focus", "log", "--json", "-", stdin={**args, **change}, fails=True)
    record = command("focus", "log", "--json", "-", stdin=args)
    assert record["isManual"] and not record["isBreak"] and not record["active"]
    assert record["elapsedSeconds"] == 1200 and "entered" not in record
    assert not command("focus", "status")["active"]
    command("focus", "log", "--json", "-", stdin=dict(args, task=other["id"]), fails=True)
    command("focus", "log", "--json", "-", stdin=dict(args, endedAt=earlier))
    update = dict(id=record["id"], minutes=25, endedAt=recent)
    command("focus", "correct", "--json", "-", stdin=update, fails=True)
    command("focus", "mark", "--id", record["id"], "--text", "Private note")
    command("focus", "correct", "--json", "-", stdin=dict(update, ifVersion=record["version"]), fails=True)
    page = command("review", "estimates", "--view", "entries")
    entry = page["items"][0]
    assert page["total"] == 1 and entry["id"] == record["id"] and entry["isManual"]
    assert "Private note" not in str(page)
    changed = command("focus", "correct", "--json", "-", stdin=dict(update, ifVersion=entry["version"]))
    assert changed["cue"] == "Private note" and changed["id"] == record["id"]
    assert command("focus", "history", "--task", task["id"])["items"][0] == changed
    report = command("review", "estimates", "--project", project["id"])
    total = report["totals"]
    assert total["completed"] == total["compared"] == 1 and total["missing"] == 0
    assert total["periodSeconds"] == total["periodManualSeconds"] == 1500
    assert total["pairedBeforePeriodSeconds"] == 1200 and total["pairedRecordedSeconds"] == 2700
    assert total["pairedEstimateSeconds"] == 2400
    assert report["items"][0]["differenceSeconds"] == 300
    assert report["items"][0]["draftMinutes"] == 45
    assert command("review", "estimates", "--days", "30")["totals"]["periodSeconds"] == 2700
    assert command("review", "estimates", "--view", "projects", "--limit", "1")["nextOffset"] == 1
    assert command("review", "estimates", "--view", "projects", "--offset", "1")["total"] == 2
    assert command("review", "estimates", "--view", "missing", "--project", "unassigned")["total"] == 1
    assert command("task", "show", "--id", task["id"])["duration"] == 40
    command("review", "estimates", "--project", "typo", fails=True)
    command("review", "estimates", "--view", "unknown", fails=True)
    command("review", "estimates", "--day", "tomorrow", fails=True)
    command("review", "estimates", "--days", "367", fails=True)

    for modern in (False, True):
        for writable in (False, True):
            with mcp(*(["--write"] if writable else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "time", "version": "1"},
                                           "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_review_estimates"]["annotations"]["readOnlyHint"]
                assert ("daymark_focus_log" in tools) == ("daymark_focus_correct" in tools) == writable

                def call(name, arguments):
                    return pipe.ask("tools/call", {"name": "daymark_" + name, "arguments": arguments}, modern=modern)

                read = call("review_estimates", {"project": project["id"]})["result"]["structuredContent"]
                assert read == report
                args = dict(task=other["id"], minutes=10,
                            endedAt=(now - timedelta(days=2 if modern else 3)).isoformat())
                if not writable:
                    assert call("focus_log", args)["error"]["code"] == -32602
                    continue
                new = call("focus_log", args)["result"]["structuredContent"]
                correction = dict(id=new["id"], ifVersion=new["version"], minutes=11, endedAt=args["endedAt"])
                assert call("focus_correct", correction)["result"]["structuredContent"]["elapsedSeconds"] == 660
                assert call("focus_correct", correction)["result"]["isError"]
    print("Manual time, completion comparisons, pagination, stale protection and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-time-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "time.sqlite")
        check()
