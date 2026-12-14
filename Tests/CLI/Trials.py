"""Trial text stays private, even when a single revealed result is shared."""
import base64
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


def digest(*fields):
    h = hashlib.sha256()
    for text in fields:
        b = text.encode()
        h.update(len(b).to_bytes(8, "big"))
        h.update(b)
    return base64.b64encode(h.digest()).decode()


def check():
    trial, row, pref = token(), token(), token()
    request = ("trial", "summary", "--id", trial)
    command(*request, fails=True)
    for preset in ("planner", "research", "monitor", "memory"):
        tools = command("mcp", "--preset", preset, "--list-tools")["tools"]
        assert all(tool["name"] != "daymark_trial_summary" for tool in tools)
    plan = dict(title="Citrine title", checks=[dict(question="Citrine check", required=True)])
    case = dict(id=row, input="Citrine input")
    for side in ["baseline", "challenger"]:
        name = "Citrine " + side
        plan[side] = dict(name=name, instructions="Citrine command")
        case[side] = dict(source={"supplied": {"_0": "Citrine output"}}, inputDigest=digest(case["input"]),
                          candidateDigest=digest(name, "Citrine command"))
    plan["cases"] = [case]
    scored = dict(a=dict(passed=[True], criticalError=False), b=dict(passed=[False], criticalError=False))
    record = dict(id=trial, revision=token(), plan=plan, phase="revealed", first=["challenger"],
                  unavailableAtReveal=[], events=[dict(id=token(), caseID=row, date="2026-01-05T16:00:00Z",
                                                       grade=dict(scored=scored))])
    expected = dict(cases=1, challengerWins=1, baselineWins=0, ties=0, bothDisqualified=0,
                    abstained=0, identityShown=0, missing=0, failed=0, unavailable=0)
    shared = dict(record, approved=expected)
    put("blindTrial", record)
    command(*request, fails=True)
    assert command("workspace", "backup")["categories"] == []
    assert not command("workspace", "search", "--query", "Citrine")["items"]
    put("blindTrial", shared)
    assert command(*request) == expected
    command("trial", "summary", fails=True)
    command("trial", "summary", "--id", token(), fails=True)
    assert not command("workspace", "search", "--query", "Citrine")["items"]
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "trials", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = pipe.ask("tools/list", modern=modern)["result"]["tools"]
            assert {tool["name"] for tool in tools if tool["name"].startswith("daymark_trial_")} == {"daymark_trial_summary"}

            def call(**params):
                response = pipe.ask("tools/call", dict(name="daymark_trial_summary", arguments=params), modern=modern)
                assert "Citrine" not in str(response) and row not in str(response)
                return response["result"]

            assert call(id=trial)["structuredContent"] == expected
            assert call(id=trial, details=True)["isError"]
            assert call(id=token())["isError"]
            for change in [record, dict(shared, phase="grading"), dict(shared, first=["baseline"])]:
                put("blindTrial", change)
                assert call(id=trial)["isError"]
                command(*request, fails=True)
            put("blindTrial", shared)
            put("preferences", dict(id=pref, disabled=["trials"]))
            assert call(id=trial)["isError"]
            command(*request, fails=True)
            put("preferences", dict(id=pref, disabled=[]))
            assert call(id=trial)["structuredContent"] == expected
    print("Exact trial consent, hidden attribution, changed totals, disable and revocation passed both MCP revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-trials-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        check()
