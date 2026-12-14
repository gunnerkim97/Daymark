"""Decision updates share opt-in totals with no identities or individual events."""
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import uuid

from decisions import save, together
from integration import LEGACY, command, mcp


def token():
    return str(uuid.uuid4()).upper()


def put(kind, record):
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                   (kind, record["id"], json.dumps(record)))


def check():
    command("updates", "status", fails=True)
    pref = token()
    private = dict(topic="PRIVATE_TOPIC", title="PRIVATE_TITLE", rationale="PRIVATE_REASON")
    first = save(private, together(private))
    member = dict(id=token(), localLabel="PRIVATE_LABEL", events=[])
    log = dict(id=first["id"], revision=token(), members=[member], shareCounts=False)
    put("decisionAudience", log)
    command("updates", "status", fails=True)
    visible = dict(topics=1, needsUpdate=0, notYetTold=1, awaitingReply=0)
    shared = dict(log, shareCounts=True)
    put("decisionAudience", shared)
    assert command("updates", "status") == visible
    command("updates", "status", "--json", "-", stdin={"names": True}, fails=True)
    other = dict(private, topic="Other decision")
    second = save(other, together(other))
    put("decisionAudience", dict(log, id=second["id"]))
    assert command("updates", "status") == visible
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "updates", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {name for name in names if name.startswith("daymark_updates_")} == {"daymark_updates_status"}

            def call(args):
                return pipe.ask("tools/call", dict(name="daymark_updates_status", arguments=args), modern=modern)["result"]

            response = call({})
            assert response["structuredContent"] == visible
            for forbidden in ("PRIVATE", member["id"], log["id"]):
                assert forbidden not in json.dumps(response)
            assert call({"id": log["id"]})["isError"]
            put("decisionAudience", log)
            assert call({})["isError"]
            put("decisionAudience", shared)
            for disabled in ("updates", "library"):
                put("preferences", dict(id=pref, disabled=[disabled]))
                assert call({})["isError"]
                command("updates", "status", fails=True)
            put("preferences", dict(id=pref, disabled=[]))
            assert call({})["structuredContent"] == visible
    print("Decision update totals, disabled modules and revocation passed on CLI and both MCP revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-updates-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        check()
