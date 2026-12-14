"""Aggregate-only status, explicit sharing and live revocation."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def token():
    return str(uuid.uuid4()).upper()


def save(kind, record):
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                   (kind, record["id"], json.dumps(record)))


def check():
    command("paper", "status", fails=True)
    key = "029A4EC8-23EB-465A-B8B1-267245CC932E"
    prefs = token()

    def allow(value):
        save("paperReturnAccess", dict(id=key, revision=token(), shareTotals=value))

    allow(True)
    assert command("paper", "status") == {"waitingPages": 0, "confirmedTasks": 0}
    page, first, second = token(), token(), token()
    timestamp = "2026-12-15T00:00:00Z"
    save("paperChecklist", dict(id=page, revision=token(), format=1, closed=False, stock="A4",
                                day="2026-12-15", issued=timestamp,
                                slots=[dict(id=first, sequence=11), dict(id=second, sequence=12)],
                                batches=[dict(id=token(), submitted=timestamp, completed=timestamp,
                                              changes=[dict(id=second, written=13)])]))
    expected = {"waitingPages": 1, "confirmedTasks": 1}
    assert command("paper", "status") == expected
    command("paper", "status", "--json", "-", stdin={"scan": "/unused"}, fails=True)
    for modern in (True, False):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "paper", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {name for name in names if name.startswith("daymark_paper_")} == {"daymark_paper_status"}

            def call(args):
                request = {"name": "daymark_paper_status", "arguments": args}
                return pipe.ask("tools/call", request, modern=modern)["result"]

            reply = call({})
            assert reply["structuredContent"] == expected
            assert all(hidden not in json.dumps(reply) for hidden in [page, first, second, timestamp])
            assert call({"shareTotals": True})["isError"]
            assert call({"page": page})["isError"]
            allow(False)
            assert call({})["isError"]
            command("paper", "status", fails=True)
            allow(True)
            for name in ["paperReturn", "tasks"]:
                save("preferences", dict(id=prefs, disabled=[name]))
                assert call({})["isError"]
            save("preferences", dict(id=prefs, disabled=[]))
            assert call({})["structuredContent"] == expected
    print("Paper return sharing, revocation and counts-only access passed on CLI and both MCP revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-paper-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
