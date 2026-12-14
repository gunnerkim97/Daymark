"""Only a person can enable aggregate access to a personal check in the desktop."""
from pathlib import Path
import json
import os
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def identifier():
    return str(uuid.uuid4()).upper()


def put(kind, value):
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                   (kind, value["id"], json.dumps(value)))


def check():
    command("before", "status", fails=True)
    task = command("task", "add", "--title", "PRIVATE_TASK", "--day", "today")
    pref = identifier()
    private = dict(id=identifier(), revision=identifier(), created="2026-11-29T01:02:03Z", moment="focus",
                   condition={"task": {"_0": task["id"]}}, instruction={"personal": {"_0": "PRIVATE_CHECK"}},
                   retired=False, shareCounts=False, marks=[])
    shared = dict(private, shareCounts=True)
    put("beforeRule", private)
    command("before", "status", fails=True)
    put("beforeRule", shared)
    expected = dict(rules=1, openTasks=1, checksDue=1, tasksToday=1)
    assert command("before", "status") == expected
    command("before", "status", "--json", "-", stdin={"include": True}, fails=True)
    put("beforeRule", dict(private, id=identifier()))
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "check", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {name for name in names if name.startswith("daymark_before_")} == {"daymark_before_status"}

            def call(args):
                request = dict(name="daymark_before_status", arguments=args)
                return pipe.ask("tools/call", request, modern=modern)["result"]

            response = call({})
            assert response["structuredContent"] == expected
            for secret in ("PRIVATE", task["id"], private["id"], private["created"]):
                assert secret not in json.dumps(response)
            assert call({"id": task["id"]})["isError"]
            for disabled in ("before", "tasks", "focus"):
                put("preferences", dict(id=pref, disabled=[disabled]))
                assert call({})["isError"]
                command("before", "status", fails=True)
            put("preferences", dict(id=pref, disabled=[]))
            put("beforeRule", dict(shared, retired=True))
            assert call({})["isError"]
            put("beforeRule", private)
            assert call({})["isError"]
            put("beforeRule", shared)
            assert call({})["structuredContent"] == expected
    print("Opt-in check totals, withdrawal and disabled dependencies passed on CLI and both MCP revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-before-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        check()
