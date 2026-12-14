"""A private Plan B comparison must not become a second task or tool feed."""
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def token():
    return str(uuid.uuid4()).upper()


def check():
    day = "2029-06-13"
    task = command("task", "add", "--title", "Artwork", "--day", day, "--time", "09:00", "--duration", "30")
    jobs = [dict(id=token(), title="Artwork", minutes=30, finishBy=630, excluded=[]),
            dict(id=token(), title="UnbookedCaptions", minutes=30, finishBy=660, excluded=[600])]
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        seq, = db.execute("SELECT seq FROM records WHERE kind='task' AND id=?", (task["id"].upper(),)).fetchone()
        reserved = dict(taskID=task["id"], slot=dict(id=jobs[0]["id"], start=540, end=570),
                        created=True, wasUndated=False, sequence=seq)
        plan = dict(id=token(), revision=token(), title="PrivateMorning", day=day, start=540, end=660,
                    gap=0, eventDuration=30, decision=585, alternatives=[600, 630],
                    busy=[dict(id=token(), start=570, end=600)], jobs=jobs, reserved=[reserved], finalBookings=[])
        db.execute("INSERT INTO records(kind,id,json) VALUES('planB',?,?)", (plan["id"], json.dumps(plan)))

    def private_fields_absent(data):
        text = json.dumps(data)
        for value in [plan["title"], plan["id"], jobs[1]["title"], jobs[1]["id"], "alternatives", "finishBy"]:
            assert value not in text

    assert command("task", "list")["total"] == 1
    assert command("plan", "day", "--day", day)["bookedMinutes"] == 30
    for query in ["PrivateMorning", "UnbookedCaptions"]:
        assert command("workspace", "search", "--query", query)["count"] == 0
    assert "planB" not in json.dumps(command("workspace", "backup"))
    command("planB", "show", "--id", plan["id"], fails=True)
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "plan-b-check", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert not any(name.lower().startswith(("daymark_planb_", "daymark_plan_b_")) for name in names)

            def read(name, **args):
                response = pipe.ask("tools/call", dict(name=name, arguments=args), modern=modern)["result"]
                private_fields_absent(response)
                return response["structuredContent"]

            assert read("daymark_task_list")["total"] == 1
            assert read("daymark_plan_day", day=day)["bookedMinutes"] == 30
            assert read("daymark_workspace_search", query="PrivateMorning")["count"] == 0
            assert "planB" not in json.dumps(read("daymark_workspace_backup"))
    print("Plan B privacy and approved Planner times passed for CLI and both MCP revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-plan-b-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        check()
