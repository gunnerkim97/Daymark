"""Run with python3 -B Tests/CLI/recurrence.py /path/to/daymarkctl."""
import os
import pathlib
import tempfile

from integration import LEGACY, command, mcp


def check():
    task = command("task", "add", "--title", "작업 점검", "--day", "2027-01-04",
                   "--deadline", "2027-01-05", "--time", "09:30")
    uid = task["id"]
    options = {"id": uid, "repeat": "weekly", "repeatDays": ["mon", "thu"], "repeatEvery": 2, "repeatCount": 4}
    preview = command("task", "occurrences", "--json", "-", stdin=options)
    assert preview["previewOnly"] and preview["version"] == task["version"]
    assert [i["localDay"] for i in preview["items"]] == ["2027-01-07", "2027-01-18", "2027-01-21"]
    assert preview["items"][0]["localDeadline"] == "2027-01-08"
    assert preview["items"][1]["time"] == "09:30"
    assert command("task", "list", "--status", "repeating")["total"] == 0
    for change in [{"repeatDays": ["mon", "MON"]}, {"repeatDays": ["holiday"]}, {"repeatEvery": 0},
                   {"repeatBasis": "completion"}, {"repeatUntil": "2027-01-31"}, {"repeatMonth": "lastDay"}]:
        command("task", "update", "--json", "-", stdin={**options, **change}, fails=True)
    ordinal = command("task", "occurrences", "--id", uid, "--repeat", "monthly",
                      "--repeatMonth", "second", "--repeatDays", "tue", "--count", "3")
    assert [i["localDay"] for i in ordinal["items"]] == ["2027-02-09", "2027-03-09", "2027-04-13"]
    command("task", "occurrences", "--id", uid, "--repeat", "monthly", "--repeatMonth", "last", fails=True)
    updated = command("task", "update", "--json", "-", stdin={**options, "ifVersion": preview["version"]})
    assert updated["repeatPreview"] == preview["items"]
    assert command("task", "list", "--status", "repeating")["total"] == 1
    shifted = command("task", "occurrences", "--id", uid, "--repeat", "daily", "--repeatEvery", "3",
                      "--repeatBasis", "completion", "--completion", "2027-02-08", "--count", "2")
    assert [i["localDay"] for i in shifted["items"]] == ["2027-02-11", "2027-02-14"]
    assert command("task", "show", "--id", uid)["version"] == updated["version"]
    successor = command("task", "complete", "--id", uid)["nextID"]
    command("task", "update", "--id", uid, "--repeat", "never", fails=True)
    command("task", "reopen", "--id", uid)
    assert command("task", "occurrences", "--id", uid)["nextID"] == successor
    assert command("task", "list", "--status", "repeating")["items"][0]["id"] == successor
    assert command("view", "preview", "--state", "repeating")["total"] == 1
    task = command("task", "show", "--id", successor)
    assert task["recurrence"]["remaining"] == 3 and task["localDay"] == "2027-01-07"
    task = command("task", "update", "--id", successor, "--repeatUntil", "2027-01-18")
    assert len(task["repeatPreview"]) == 1 and "remaining" not in task["recurrence"]
    skip = command("task", "occurrences", "--id", successor, "--resume", "2027-01-11")
    assert skip["previewOnly"] and skip["skipped"] == 1
    assert skip["before"]["localDay"] == "2027-01-07" and skip["after"]["localDay"] == "2027-01-18"
    command("task", "occurrences", "--id", successor, "--resume", "next", "--count", "1", fails=True)
    command("task", "advance", "--id", successor, "--resume", "next", "--digest", "bad", fails=True)
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "repeats", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert tools["daymark_task_occurrences"]["annotations"]["readOnlyHint"]
            assert "daymark_task_update" not in tools and "daymark_task_advance" not in tools
            call = {"name": "daymark_task_occurrences", "arguments": {"id": successor}}
            result = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
            assert result["items"] == task["repeatPreview"] and result["previewOnly"]
    command("task", "update", "--id", successor, "--notes", "Newer")
    command("task", "advance", "--id", successor, "--resume", "2027-01-11", "--digest", skip["digest"], fails=True)
    fresh = command("task", "occurrences", "--id", successor, "--resume", "next")
    advance = command("task", "advance", "--id", successor, "--resume", "next", "--digest", fresh["digest"])
    assert advance["after"]["localDay"] == "2027-01-18" and not advance["previewOnly"]
    assert advance["after"]["id"] == successor and not advance["after"]["done"]
    assert advance["after"]["notes"] == "Newer" and advance["after"]["repeatPreview"] == []
    command("task", "occurrences", "--id", successor, "--resume", "next", fails=True)
    stopped = command("task", "update", "--id", successor, "--repeat", "never")
    assert "recurrence" not in stopped and stopped["repetition"] == "never"
    assert command("task", "list", "--status", "repeating")["total"] == 0
    print("Repeat previews, intervals, linked history, saved views and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-repeat-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
