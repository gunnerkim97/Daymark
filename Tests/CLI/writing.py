"""Exercise both MCP protocols with a synthetic one-section desktop invitation."""
import base64
from datetime import datetime, timedelta, timezone
import hashlib
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def identity():
    return str(uuid.uuid4()).upper()


def check():
    assert command("writing", "invitations") == {"items": [], "total": 0}
    section = {"id": identity(), "title": "Morning", "body": "안녕, harbor.", "finished": False}
    private = {"id": identity(), "title": "Private heading", "body": "Private text", "finished": False}
    now = datetime.now(timezone.utc)
    manuscript = {"id": identity(), "revision": identity(), "updatedAt": now.strftime("%Y-%m-%dT%H:%M:%SZ"),
                  "draft": {"title": "Private book", "sections": [section, private], "sources": []}}
    fingerprint = hashlib.sha256(json.dumps(section, ensure_ascii=False, separators=(",", ":"), sort_keys=True).encode()).digest()
    invitation = {"id": manuscript["id"], "revision": manuscript["revision"], "token": identity(),
                  "sectionID": section["id"], "fingerprint": base64.b64encode(fingerprint).decode(),
                  "expires": (now + timedelta(minutes=30)).strftime("%Y-%m-%dT%H:%M:%SZ")}

    def put(kind, value):
        with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
            db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES (?,?,?)",
                       (kind, value["id"], json.dumps(value)))

    put("manuscript", manuscript)
    assert command("writing", "invitations")["total"] == 0
    command("writing", "read", "--token", manuscript["id"], fails=True)
    command("writing", "suggest", "--token", "malformed", "--body", "Oops", fails=True)
    command("writing", "invitations", "--body", "extra", fails=True)
    put("writingReview", invitation)
    token = invitation["token"]
    result = {"title": section["title"], "body": section["body"]}
    assert command("writing", "read", "--token", token) == result
    command("writing", "suggest", "--token", token, "--body", "Injected ⟦Q:22222222⟧", fails=True)
    assert command("writing", "read", "--token", token) == result

    for modern in (False, True):
        for writable in (False, True):
            invitation["token"] = identity()
            put("writingReview", invitation)
            token = invitation["token"]
            with mcp(*(["--write"] if writable else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY,
                             "clientInfo": {"name": "writing", "version": "1"}, "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                catalog = pipe.ask("tools/list", modern=modern)["result"]["tools"]
                tools = {tool["name"]: tool for tool in catalog if tool["name"].startswith("daymark_writing_")}
                assert tools["daymark_writing_invitations"]["annotations"]["readOnlyHint"]
                assert tools["daymark_writing_read"]["annotations"]["readOnlyHint"]
                assert ("daymark_writing_suggest" in tools) == writable
                assert len(tools) == 2 + int(writable)

                def invoke(name, **fields):
                    request = {"name": "daymark_writing_" + name, "arguments": fields}
                    return pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"]

                assert invoke("invitations") == {"items": [{"token": token, "expires": invitation["expires"]}], "total": 1}
                assert invoke("read", token=token) == result
                if writable:
                    assert invoke("suggest", token=token, body="Harbor light.") == {"status": "awaitingReview"}
                    assert invoke("invitations")["total"] == 0
                    command("writing", "read", "--token", token, fails=True)
                    command("writing", "suggest", "--token", token, "--body", "Overwrite", fails=True)
            with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
                stored = db.execute("SELECT json FROM records WHERE kind='manuscript'").fetchone()[0]
                assert json.loads(stored) == manuscript
    put("writingReview", invitation)
    section["body"] = "Private replacement"
    put("manuscript", manuscript)
    command("writing", "read", "--token", token, fails=True)
    assert command("writing", "invitations")["total"] == 0
    put("preferences", {"id": identity(), "disabled": ["writing"]})
    command("writing", "invitations", fails=True)
    print("Writing invitations, proposal review and privacy passed on CLI and both MCP protocols.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-writing-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(folder) / "test.sqlite")
        check()
