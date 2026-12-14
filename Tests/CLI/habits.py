"""Manual check-ins, automatic activity, daily history and read-only MCP."""
import os
import pathlib
import tempfile
from integration import command, mcp, LEGACY


def check():
    item = command("habit", "add", "--title", "Read", "--unit", "pages", "--target", "15")
    identity = ("--id", item["id"])
    log = ("habit", "log", *identity)
    command(*log, "--amount", "10", fails=True)
    entry = command(*log, "--ifVersion", item["version"], "--amount", "7")
    command(*log, "--ifVersion", item["version"], "--amount", "15", fails=True)
    previous = command("habit", "history", *identity)
    assert previous["today"]["state"] == "partial" and previous["today"]["amount"] == 7
    assert previous["days"][-2]["state"] == "earlier" and len(previous["days"]) == 28
    for args in [("--amount", "2", "--day", "tomorrow"), ("--amount", "-5"),
                 ("--amount", "1", "--skipped", "true"), ("--skipped", "false")]:
        command(*log, "--ifVersion", entry["version"], *args, fails=True)
    skipped = command(*log, "--ifVersion", entry["version"], "--skipped", "true")
    assert command("habit", "history", *identity)["today"]["state"] == "skipped"
    filled = command(*log, "--ifVersion", skipped["version"], "--amount", "15")
    today = command("habit", "history", *identity, "--days", "1")
    assert today["met"] == today["scheduled"] == today["bestStreak"] == 1
    paused = command("habit", "update", *identity, "--ifVersion", filled["version"], "--paused", "true")
    assert command("habit", "list")["total"] == 0
    assert command("habit", "list", "--paused", "true")["total"] == 1
    command("habit", "update", *identity, "--ifVersion", paused["version"], "--paused", "false")
    assert command("habit", "history", *identity, "--days", "1")["today"]["amount"] == 15

    auto = command("habit", "add", "--title", "Reviews", "--measure", "tasks", "--tag", "proof")
    command("habit", "log", "--id", auto["id"], "--ifVersion", auto["version"], "--amount", "10", fails=True)
    task = command("task", "add", "--title", "Private draft", "--tags", "proof")
    command("task", "complete", "--id", task["id"])
    counted = command("habit", "history", "--id", auto["id"], "--days", "7")
    assert counted["today"]["state"] == "met" and "Private draft" not in str(counted)
    command("habit", "add", "--title", "Bad", "--weekdays", "mon,mon", fails=True)
    command("habit", "add", "--title", "Bad", "--measure", "focus", "--target", "1441", fails=True)
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "goals", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {x["name"]: x for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert tools["daymark_habit_history"]["annotations"]["readOnlyHint"]
            assert "daymark_habit_add" not in tools and "daymark_habit_log" not in tools
            report = pipe.ask("tools/call", {"name": "daymark_habit_history",
                              "arguments": {"id": auto["id"], "days": 7}}, modern=modern)
            assert report["result"]["structuredContent"] == counted
    print("Manual goals, skips, stale edits, pausing, private task totals and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-habits-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
