"""Return windows publishes only opted-in counts over both tool revisions."""
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def key():
    return str(uuid.uuid4()).upper()


def save(kind, value):
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)", (kind, value["id"], json.dumps(value)))


def check():
    none = dict(windows=0, readyMarks=0, overnight=0)
    expected = dict(windows=1, readyMarks=1, overnight=1)
    assert command("returns", "status") == none
    command("returns", "status", "--json", "-", stdin={"records": True}, fails=True)
    launch = dict(id=key(), start="2030-06-12T14:45:00Z", duration=15, origin="created", version=1)
    result = dict(id=key(), start="2030-06-12T15:30:00Z", duration=15, origin="inbox", version=2)
    record = dict(id=key(), revision=key(), launch=launch, check=result, processMinutes=30, graceMinutes=15,
                  nextDay=True, zone="Asia/Seoul", actualReady="2030-06-12T15:30:00Z", shareCounts=False)
    save("returnWindow", record)
    assert command("returns", "status") == none
    assert command("workspace", "backup")["categories"] == []
    allowed = dict(record, id=key(), revision=key(), shareCounts=True)
    save("returnWindow", allowed)
    assert command("returns", "status") == expected
    prefs = key()
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "returns", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = pipe.ask("tools/list", modern=modern)["result"]["tools"]
            names = [row["name"] for row in tools if row["name"].startswith("daymark_returns_")]
            assert names == ["daymark_returns_status"]

            def call(args):
                return pipe.ask("tools/call", dict(name="daymark_returns_status", arguments=args), modern=modern)["result"]

            response = call({})
            assert response["structuredContent"] == expected
            assert not any(token in json.dumps(response) for token in [record["id"], launch["id"], "Seoul", "2030"])
            assert call({"id": record["id"]})["isError"]
            save("returnWindow", dict(allowed, shareCounts=False))
            assert call({})["structuredContent"] == none
            save("returnWindow", allowed)
            for disabled in ["returnWindows", "tasks", "planner"]:
                save("preferences", dict(id=prefs, disabled=[disabled]))
                assert call({})["isError"]
                command("returns", "status", fails=True)
            save("preferences", dict(id=prefs, disabled=[]))
            assert call({})["structuredContent"] == expected
    # An intentional edit can leave a linked visit without its previous
    # time. Outstanding automatic proposals must skip that task until review.
    task = command("task", "add", "--title", "Check print", "--duration", "15")
    args = ["--day", "tomorrow"]
    preview = command("plan", "preview", *args)
    fit = command("plan", "fit", *args)["suggestions"][0]
    assert fit["task"]["id"] == task["id"]
    private = dict(record, id=key(), revision=key(), launch=dict(launch, id=key()), check=dict(result, id=task["id"]))
    save("returnWindow", private)
    command("plan", "apply", *args, "--digest", preview["digest"], fails=True)
    command("plan", "reserve", *args, "--id", task["id"], "--digest", fit["digest"], fails=True)
    assert command("plan", "preview", *args)["changes"] == []
    assert command("plan", "fit", *args)["total"] == 0
    assert command("task", "show", "--id", task["id"]).get("minute") is None
    other = command("task", "add", "--title", "Separate task", "--duration", "15")
    fresh = command("plan", "fit", *args)
    assert [row["task"]["id"] for row in fresh["suggestions"]] == [other["id"]]
    assert command("returns", "status") == expected
    print("Return window sharing, revocation, linked task protection and both MCP versions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-returns-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "demo.sqlite")
        check()
