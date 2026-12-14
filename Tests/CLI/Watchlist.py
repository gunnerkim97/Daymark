"""Aggregate-only snapshots on an isolated workspace, including both MCP revisions."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def check():
    empty = {"sources": 0, "savedVersions": 0, "pendingChanges": 0}
    populated = {"sources": 1, "savedVersions": 2, "pendingChanges": 1}
    assert command("watchlist", "status") == empty
    command("watchlist", "status", "--json", "-", stdin={"includeText": True}, fails=True)

    def token():
        return str(uuid.uuid4()).upper()

    pref_id = token()

    def save(kind, record):
        with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
            db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                       (kind, record["id"], json.dumps(record)))

    baseline = dict(id=token(), date="2026-12-14T00:00:00Z", checksum="private", count=0, decisions={})
    update = dict(id=token(), date="2026-12-15T00:00:00Z", checksum="private", count=2,
                  decisions={"1": {"reviewed": True, "taskID": token()}})
    save("watchEntry", dict(id=token(), revision=token(), fileName="sensitive.md",
                            taskIDs=[token()], versions=[baseline, update]))
    # The command must not open, decode or reveal any stored snapshot.
    save("watchCopy", dict(id=token(), body="sensitive"))
    # A deleted or excluded Library note cannot contribute to counts.
    save("watchEntry", dict(id=token(), revision=token(), noteID=token(),
                            taskIDs=[], versions=[baseline, update]))
    assert command("watchlist", "status") == populated
    for modern in (True, False):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "watchlist", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {name for name in names if name.startswith("daymark_watchlist_")} == {"daymark_watchlist_status"}

            def call(args):
                request = {"name": "daymark_watchlist_status", "arguments": args}
                return pipe.ask("tools/call", request, modern=modern)["result"]

            reply = call({})
            assert reply["structuredContent"] == populated and "sensitive" not in json.dumps(reply)
            assert call({"body": True})["isError"]
            save("preferences", dict(id=pref_id, disabled=["watchlist"]))
            assert call({})["isError"]
            command("watchlist", "status", fails=True)
            save("preferences", dict(id=pref_id, disabled=[]))
            assert call({})["structuredContent"] == populated
    print("Watchlist aggregate-only CLI, both MCP revisions, missing sources and disabled modules passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-watchlist-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
