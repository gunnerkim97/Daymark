"""Days together exposes counts only for plans a person elected to share."""
import hashlib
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
    empty = dict(plans=0, pins=0, preferred=0)
    visible = dict(plans=1, pins=2, preferred=1)
    assert command("days", "status") == empty
    command("days", "status", "--json", "-", stdin={"participants": True}, fails=True)
    pref = token()
    people = [dict(id=token(), name=name, allowance=1, week=["unknown"] * 7, exceptions=[])
              for name in ("Private name", "개인 일정")]
    plan = dict(id=token(), revision=token(), title="Private break", first="2029-06-13", length=4, count=6,
                people=people, followsHours=False, protectedIDs=[], shareCounts=False,
                pins=[dict(start="2029-06-13", preferred=False), dict(start="2029-06-15", preferred=True)])
    put("daysTogether", plan)
    # The general backup report must not provide a second way to count plans.
    assert command("workspace", "backup")["categories"] == []
    db = Path(os.environ["DAYMARK_DATABASE"])
    key = hashlib.sha256(db.name.encode()).hexdigest()[:24]
    receipt = {"version": 1, "digest": "a" * 64, "bytes": 16384, "verifiedAt": "2026-01-01T00:00:00Z",
               "testedRecords": 0, "inventory": {"entries": ["days", {"count": 3, "digest": "b" * 64}]}}
    (db.parent / (".daymark-backup-" + key + ".json")).write_text(json.dumps(receipt))
    report = command("workspace", "backup")
    assert report["categories"] == [] and report["changedCategories"] == []
    assert command("days", "status") == empty
    shared = dict(plan, id=token(), shareCounts=True)
    put("daysTogether", shared)
    assert command("days", "status") == visible
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "days", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {name for name in names if name.startswith("daymark_days_")} == {"daymark_days_status"}

            def call(args):
                return pipe.ask("tools/call", dict(name="daymark_days_status", arguments=args), modern=modern)["result"]

            backup = pipe.ask("tools/call", dict(name="daymark_workspace_backup", arguments={}), modern=modern)["result"]
            assert "days" not in json.dumps(backup) and "structuredContent" in backup
            response = call({})
            assert response["structuredContent"] == visible and "Private" not in json.dumps(response)
            assert call({"id": plan["id"]})["isError"]
            put("daysTogether", dict(shared, shareCounts=False))
            assert call({})["structuredContent"] == empty
            put("daysTogether", shared)
            put("preferences", dict(id=pref, disabled=["days"]))
            assert call({})["isError"]
            command("days", "status", fails=True)
            put("preferences", dict(id=pref, disabled=[]))
            assert call({})["structuredContent"] == visible
    print("Days together aggregate consent, revocation, disabled module and both MCP versions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-days-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        check()
