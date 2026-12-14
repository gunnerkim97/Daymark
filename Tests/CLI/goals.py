"""A goal with a declining manual reading, task evidence and a dated habit."""
import os
import pathlib
import tempfile
from integration import command, mcp, LEGACY


def check():
    item = command("goal", "add", "--title", "Finish the book", "--name", "Turnaround",
                   "--baseline", "10", "--target", "2", "--unit", "days", "--why", "Private reason",
                   "--end", "tomorrow")
    identity = ("--id", item["id"])
    measure = ("goal", "measure", *identity)
    task = command(*measure, "--ifVersion", item["version"], "--name", "Articles",
                   "--source", "tasks", "--tag", "Proof", "--target", "2")
    command(*measure, "--ifVersion", item["version"], "--name", "Duplicate revision", "--target", "1", fails=True)
    checkin = ("goal", "checkin", *identity, "--ifVersion", task["version"])
    command(*checkin, "--measure", task["measure"], "--amount", "1", fails=True)
    command(*checkin, "--amount", "5", fails=True)
    command(*checkin, "--note", "too early", "--day", "tomorrow", fails=True)
    log = command(*checkin, "--measure", item["measure"], "--amount", "6",
                  "--note", "Private journal", "--outlook", "confident")
    done = command("task", "add", "--title", "Private article", "--tags", "proof")
    command("task", "complete", "--id", done["id"])
    assert command("goal", "show", *identity)["progress"] == 0.5
    habit = command("habit", "add", "--title", "Private ritual")
    command("habit", "log", "--id", habit["id"], "--ifVersion", habit["version"], "--amount", "1")
    linked = command(*measure, "--ifVersion", log["version"], "--name", "Daily writing", "--target", "2",
                     "--source", "habit", "--habit", habit["id"])
    report = command("goal", "show", *identity)
    assert [row["actual"] for row in report["readings"]] == [6, 1, 1] and report["progress"] == 0.5
    assert "Private" not in str(report) and "Private" not in str(command("goal", "list"))
    assert command("goal", "show", *identity, "--notes", "true")["checkIns"][0]["note"] == "Private journal"
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "goals", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            available = {x["name"] for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert "daymark_goal_list" in available
            assert not any("daymark_goal_" + x in available for x in ["add", "measure", "checkin", "update"])
            value = pipe.ask("tools/call", {"name": "daymark_goal_show", "arguments": {"id": item["id"]}}, modern=modern)
            assert value["result"]["structuredContent"] == report
    command("goal", "update", *identity, "--ifVersion", linked["version"], "--archived", "true")
    assert command("goal", "list")["total"] == 0
    assert command("goal", "list", "--archived", "true")["total"] == 1
    print("Goal readings, evidence privacy, manual decreases, stale edits and read-only MCP passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-outcomes-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
