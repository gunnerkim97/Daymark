"""Check scoped, one-use delivery reports with both tool protocols."""
import hashlib
import json
import os
from pathlib import Path
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def new():
    return str(uuid.uuid4()).upper()


def put(kind, record):
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                   (kind, record["id"], json.dumps(record)))


def check():
    key, row, ticket, rev = new(), new(), new(), new()
    fields = dict(board=key, delivery=row, ticket=ticket)
    read = ("waits", "status", "--json", "-")
    command(*read, stdin=fields, fails=True)
    record = dict(id=key, title="Beryl launch", revision=rev, updated="2026-01-03T00:00:00Z",
                  items=[dict(id=row, requirement=dict(title="Beryl sample", owner="Private name",
                                                       outside=False, alternatives=[]))])
    put("waitBoard", record)
    command(*read, stdin=fields, fails=True)
    assert command("workspace", "backup")["categories"] == []
    assert not command("workspace", "search", "--query", "Beryl")["items"]
    record["items"][0]["ticketDigest"] = hashlib.sha256(ticket.encode()).hexdigest()
    put("waitBoard", record)
    expected = {"state": "ready", "revision": rev, "canReportDelivery": True}
    assert command(*read, stdin=fields) == expected
    command(*read, stdin=dict(fields, delivery=new()), fails=True)
    req = ("waits", "report", "--json", "-")
    command(*req, stdin=dict(fields, revision=new(), state="waiting"), fails=True)
    signal = dict(fields, revision=rev, state="delivered")
    assert command(*req, stdin=signal) == {"pendingReview": True}
    command(*req, stdin=signal, fails=True)
    command(*read, stdin=fields, fails=True)
    for modern in (False, True):
        for write in (False, True):
            put("waitBoard", record)
            with mcp(*(["--write"] if write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                            "clientInfo": {"name": "waits", "version": "1"}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = pipe.ask("tools/list", modern=modern)["result"]["tools"]
                names = [item["name"] for item in tools]
                assert ("daymark_waits_report" in names) == write

                def call(tool, params):
                    reply = pipe.ask("tools/call", dict(name="daymark_waits_" + tool, arguments=params), modern=modern)
                    assert "Beryl" not in str(reply) and ticket not in str(reply) and "Private name" not in str(reply)
                    return reply["result"]

                assert call("status", fields)["structuredContent"] == expected
                assert call("status", dict(fields, ticket=new()))["isError"]
                if write:
                    assert call("report", signal)["structuredContent"] == {"pendingReview": True}
                    assert call("status", fields)["isError"]
                    assert call("report", signal)["isError"]
                else:
                    record["items"][0].pop("ticketDigest")
                    put("waitBoard", record)
                    assert call("status", fields)["isError"]
                    record["items"][0]["ticketDigest"] = hashlib.sha256(ticket.encode()).hexdigest()
    put("waitBoard", record)
    put("preferences", {"id": new(), "disabled": ["waits"]})
    command(*read, stdin=fields, fails=True)
    command(*req, stdin=signal, fails=True)
    print("One-use wait reports, revision binding, revocation and private names passed CLI and both MCP revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-waits-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        check()
