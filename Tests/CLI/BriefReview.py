"""Verify the opt-in snapshot, exact response and live revocation on a running MCP process."""
import datetime
import hashlib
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
        return db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                          (kind, record["id"], json.dumps(record))).lastrowid


def check():
    command("requirements", "status", fails=True)
    now = datetime.datetime.now(datetime.timezone.utc).replace(microsecond=0)
    fmt = lambda offset: (now + datetime.timedelta(seconds=offset)).strftime("%Y-%m-%dT%H:%M:%SZ")
    prefs = token()
    setting = save("preferences", dict(id=prefs, disabled=[]))
    key = "A134F481-0C10-42DF-B503-475AA7D02A6B"
    text = "UNSHARED-DRAFT"
    source = token()
    rows = [dict(id=token(), revision=token(), text=f"PRIVATE-ASK-{i}", deliverable="PRIMARY") for i in range(3)]
    for i in range(2):
        sample = text[i: i + 1]
        rows[i]["passage"] = dict(id=token(), requirementRevision=rows[i]["revision"], draftRevision=source,
                                  range=[i, 1], digest=hashlib.sha256(sample.encode()).hexdigest(), line=1, lastLine=1,
                                  repeated=False, copied=False)
    rows[0]["check"] = dict(id=token(), passageID=rows[0]["passage"]["id"], checkedAt=fmt(-30), note="PERSONAL")
    sheet = dict(id=token(), revision=token(), title="PRIVATE-BRIEF", draft=dict(written={"_0": text}),
                 draftRevision=source, draftNumber=1, requirements=rows, updatedAt=fmt(-10))
    save("briefReview", sheet)
    command("requirements", "status", fails=True)

    def grant(start):
        save("briefCountAccess", dict(id=key, revision=token(), brief=sheet["id"], briefRevision=sheet["revision"],
                                      preferences=setting, workspace=os.stat(os.environ["DAYMARK_DATABASE"]).st_ino,
                                      starts=fmt(start), ends=fmt(start + 1800)))

    expected = {"checked": 1, "linked": 2, "missing": 1}
    grant(-1)
    assert command("requirements", "status") == expected
    command("requirements", "status", "--json", "-", stdin={"text": text}, fails=True)
    hidden = [text, key, sheet["title"], sheet["id"], sheet["revision"], source, "PRIVATE-ASK", "PERSONAL", "PRIMARY"]
    for modern in (True, False):
        grant(-1)
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "brief-check", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {name for name in names if name.startswith("daymark_requirements_")} == {"daymark_requirements_status"}

            def call(args):
                request = {"name": "daymark_requirements_status", "arguments": args}
                result = pipe.ask("tools/call", request, modern=modern)["result"]
                assert all(secret not in json.dumps(result) for secret in hidden)
                return result

            assert call({})["structuredContent"] == expected
            for invalid in [{"share": True}, {"id": token()}, {"draft": "yes"}]:
                assert call(invalid)["isError"]
            for start in [-1800, 120]:
                grant(start)
                assert call({})["isError"]
                command("requirements", "status", fails=True)
            grant(-1)
            assert call({})["structuredContent"] == expected
            sheet["revision"] = token()
            save("briefReview", sheet)
            assert call({})["isError"]
            for module in ["briefReview", "agents"]:
                setting = save("preferences", dict(id=prefs, disabled=[module]))
                grant(-1)
                assert call({})["isError"]
                setting = save("preferences", dict(id=prefs, disabled=[]))
                assert call({})["isError"]
            grant(-1)
            assert call({})["structuredContent"] == expected
            with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
                db.execute("DELETE FROM records WHERE kind = ?", ("briefCountAccess",))
            assert call({})["isError"]
            command("requirements", "status", fails=True)
    print("Check the brief counts, stale grants, expiry and immediate revocation passed on CLI and both MCP revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-brief-review-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
