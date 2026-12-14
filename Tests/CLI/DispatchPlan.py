"""Dispatch exposes counts only for trips a person elected to share."""
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def token():
    return str(uuid.uuid4()).upper()


def put(kind, record):
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                   (kind, record["id"], json.dumps(record)))


def check():
    empty = dict(trips=0, reserved=0, visitsLeft=0)
    visible = dict(trips=1, reserved=1, visitsLeft=1)
    assert command("dispatch", "status") == empty
    command("dispatch", "status", "--json", "-", stdin={"places": True}, fails=True)
    pref = token()
    visit = token()
    window = dict(opens=0, closes=1440)
    stop = dict(id=visit, place="Private stop", service=15, first=window, optional=False)
    schedule = dict(id=visit, arrival=550, travel=10, usesDefault=True, start=550, end=565, window=window)
    route = dict(visits=[schedule], skipped=[], returnTravel=10, usesDefault=True, leave=540, finish=575)
    trip = dict(id=token(), revision=token(), title="Private schedule", day="2029-06-13", origin="Hidden address",
                leave=540, defaultTravel=10, stops=[stop], travel=[], useWorkHours=True,
                shareCounts=False, booking=dict(route=route, visited=0, blocks=[]))
    put("dispatchPlan", trip)
    assert command("dispatch", "status") == empty
    shared = dict(trip, id=token(), shareCounts=True)
    put("dispatchPlan", shared)
    assert command("dispatch", "status") == visible
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "dispatch", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {name for name in names if name.startswith("daymark_dispatch_")} == {"daymark_dispatch_status"}

            def call(args):
                return pipe.ask("tools/call", dict(name="daymark_dispatch_status", arguments=args), modern=modern)["result"]

            response = call({})
            assert response["structuredContent"] == visible and "Private" not in json.dumps(response)
            assert call({"id": trip["id"]})["isError"]
            put("dispatchPlan", dict(shared, shareCounts=False))
            assert call({})["structuredContent"] == empty
            put("dispatchPlan", shared)
            put("preferences", dict(id=pref, disabled=["dispatch"]))
            assert call({})["isError"]
            command("dispatch", "status", fails=True)
            put("preferences", dict(id=pref, disabled=[]))
            assert call({})["structuredContent"] == visible
    print("Dispatch aggregate consent, revocation, disabled module and both MCP versions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-dispatch-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        check()
