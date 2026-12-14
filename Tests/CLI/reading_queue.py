"""Local queue fixture. No network, model or real workspace access."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from integration import command, mcp, LEGACY


def fixture(path):
    # Install an archived, previously generated feed in a fresh temporary file.
    # No requests to a feed host or writes to existing Daymark records.
    assert not path.exists()
    address = "https://example.org/story?utm_medium=test"
    stamp = "2026-02-19T13:00:00Z"
    note_id = str(uuid.uuid4()).upper()
    note = dict(id=note_id, title="Saved headlines", createdAt=stamp, updatedAt=stamp, origin="Routine",
                tags=["Research"], sourceURL="https://example.org/rss", links=[],
                body=f"## Recent headlines (2)\n\n### [스튜디오]({address})\n\nMaterials\n\n### No link",
                digest={"reading": {"repositories": False, "firstRun": True,
                                    "articles": [dict(title="스튜디오", detail="Materials", address=address),
                                                 dict(title="No link", detail="")]}})
    with sqlite3.connect(path) as db:
        db.execute("CREATE TABLE records (seq INTEGER PRIMARY KEY AUTOINCREMENT, "
                   "kind TEXT NOT NULL,id TEXT NOT NULL,json TEXT NOT NULL,UNIQUE(kind,id))")
        db.execute("INSERT INTO records(kind,id,json) VALUES('note',?,?)", (note_id, json.dumps(note)))
    return address, note_id


def check(path):
    address, note_id = fixture(path)
    page = command("reading", "list", "--limit", "1")
    assert page["total"] == 2 and page["nextOffset"] == 1
    first = page["items"][0]
    assert first["title"] == "스튜디오" and first["url"] == address and first["note"] == note_id
    assert not first["saved"] and not first["read"]
    assert command("reading", "list", "--provider", "feed", "--query", "튜디")["items"] == [first]
    assert command("reading", "list", "--provider", "githubStars")["total"] == 0
    assert command("reading", "list", "--note", note_id)["total"] == 2
    assert command("reading", "list", "--routine", str(uuid.uuid4()))["total"] == 0
    detail = command("reading", "show", "--id", first["id"])
    assert address in detail["taskDraft"]["notes"]
    assert command("task", "list")["total"] == 0
    empty = command("reading", "list", "--offset", "1")["items"][0]
    assert empty["title"] == "No link" and "url" not in empty
    mark = {"id": first["id"], "ifVersion": first["version"], "read": True}
    command("reading", "mark", "--id", first["id"], "--read", "true", fails=True)
    assert command("reading", "mark", "--json", "-", stdin=mark)["changed"]
    command("reading", "mark", "--json", "-", stdin=mark, fails=True)
    assert command("reading", "list", "--view", "unread")["items"] == [empty]
    q = command("research", "add", "--title", "How is the paper made?")
    args = dict(id=first["id"], question=q["id"])
    preview = command("reading", "preview", "--json", "-", stdin=args)
    assert preview["sourceURL"] == address and preview["links"] == [note_id]
    assert command("note", "list")["total"] == 1
    command("reading", "save", "--id", first["id"], "--digest", preview["digest"], fails=True)
    source = command("reading", "save", "--json", "-", stdin=dict(args, digest=preview["digest"]))
    assert source["readingItemID"] == first["id"] and source["links"] == [note_id]
    assert command("research", "show", "--id", q["id"])["sourceIDs"] == [source["id"]]
    command("reading", "save", "--json", "-", stdin=dict(args, digest=preview["digest"]), fails=True)
    assert command("reading", "list", "--view", "saved")["total"] == 1
    assert command("reading", "show", "--id", first["id"])["matches"][0]["fromItem"]
    for modern in [False, True]:
        for allow_write in [False, True]:
            with mcp(*(["--write"] if allow_write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY,
                             "clientInfo": {"name": "reader", "version": "1"}, "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_reading_preview"]["annotations"]["readOnlyHint"]
                assert tools["daymark_reading_review"]["annotations"]["readOnlyHint"]
                assert ("daymark_reading_apply" in tools) == allow_write
                assert ("daymark_reading_save" in tools) == ("daymark_reading_mark" in tools) == allow_write
                def call(name, params):
                    return pipe.ask("tools/call", {"name": "daymark_reading_" + name, "arguments": params},
                                    modern=modern)["result"]["structuredContent"]
                assert call("list", {"view": "saved"})["total"] == 1
                current = call("show", {"id": empty["id"]})
                assert "url" not in current
                if allow_write:
                    assert call("mark", {"id": empty["id"], "read": not current["read"],
                                         "ifVersion": current["version"]})["changed"]
    assert command("reading", "list", "--view", "unread")["items"] == [empty]
    before = command("reading", "show", "--id", first["id"])
    command("reading", "mark", "--id", first["id"], "--read", "false", "--ifVersion", before["version"])
    ids = [first["id"], empty["id"]]
    batch = command("reading", "review", "--json", "-", stdin={"items": ids})
    assert batch["count"] == 2
    command("reading", "apply", "--json", "-", stdin={"items": ids[1:], "digest": batch["digest"]}, fails=True)
    assert command("reading", "list", "--view", "unread")["total"] == 2
    assert command("reading", "apply", "--json", "-", stdin={"items": ids, "digest": batch["digest"]})["readCount"] == 2
    assert command("reading", "list", "--view", "read")["total"] == 2
    command("reading", "apply", "--json", "-", stdin={"items": ids, "digest": batch["digest"]}, fails=True)
    print("Reading queue filters, offline source provenance, stale writes, linked research and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-reading-") as scratch:
        workspace = pathlib.Path(scratch) / "fixture.sqlite"
        os.environ["DAYMARK_DATABASE"] = str(workspace)
        check(workspace)
