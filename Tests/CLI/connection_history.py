"""Synthetic metadata and read-only connection history. No provider calls."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from datetime import datetime, timezone, timedelta
from integration import command, mcp, LEGACY


def fresh():
    return str(uuid.uuid4()).upper()


def check(path):
    profile, missing, task = fresh(), fresh(), fresh()
    private = "PRIVATE-WORKSPACE-TEXT"
    now = datetime.now(timezone.utc).replace(microsecond=0) - timedelta(minutes=1)

    def stamp(delta):
        return (now - timedelta(seconds=delta)).isoformat(timespec="seconds").replace("+00:00", "Z")

    def run(age, status="completed", model="gemini-4-neon", seconds=4, output=311, **overrides):
        row = dict(id=fresh(), title=private, agent="Editorial", profileID=profile, provider="gemini-cli",
                   status=status, model=model, role="writer", createdAt=stamp(age+10), updatedAt=stamp(age),
                   startedAt=stamp(age+seconds), finishedAt=stamp(age), prompt=private, output=private,
                   summary=private, taskID=task, noteIDs=[fresh()], usage={}, sequence=0, destination=private)
        if output is not None:
            row["usage"] = dict(outputTokens=output)
        row.update(overrides)
        return row

    records = [run(0), run(100, seconds=8, output=None), run(120, status="failed", model="auto"),
               run(200, model="gemini-4-carbon", seconds=3, output=1000, role="researcher"),
               run(210, status="cancelled"), run(240, status="blocked", finishedAt=None),
               run(260, profileID=missing, seconds=-1), run(280, provider="external"),
               run(300, profileID=None), run(86400*66)]
    with sqlite3.connect(path) as db:
        db.execute("CREATE TABLE records (seq INTEGER PRIMARY KEY AUTOINCREMENT, "
                   "kind TEXT NOT NULL,id TEXT NOT NULL,json TEXT NOT NULL,UNIQUE(kind,id))")
        saved = dict(id=profile, provider="gemini-cli", name="편집", model="auto", endpoint=private, hasKey=False)
        db.execute("INSERT INTO records(kind,id,json) VALUES('agentProfile',?,?)", (profile, json.dumps(saved)))
        for row in records:
            db.execute("INSERT INTO records(kind,id,json) VALUES('agentRun',?,?)", (row["id"], json.dumps(row)))
        before = db.execute("SELECT * FROM records ORDER BY seq").fetchall()

    history = command("connection", "history", "--limit", "1")
    assert "from" in history and "untilExclusive" in history and history["period"] == "30d"
    assert history["total"] == 2 and history["nextOffset"] == 1
    summary = history["items"][0]
    assert summary["profile"] == profile and summary["name"] == "편집"
    assert summary["attempts"] == 6 and summary["completed"] == 3 and summary["failed"] == 1
    assert summary["resolved"] == 4 and summary["completionRate"] == 0.75
    assert summary["active"] == summary["cancelled"] == 1
    assert summary["latestFailureID"] == records[2]["id"] and summary["sampled"] == 3
    assert command("connection", "history", "--offset", "1")["items"][0]["saved"] is False
    assert command("connection", "history", "--period", "all")["items"][0]["completed"] == 4
    assert command("connection", "history", "--role", "planner")["total"] == 0
    assert command("connection", "history", "--task", fresh())["total"] == 0
    assert command("connection", "history", "--role", "writer", "--length", "under500")["items"][0]["sampled"] == 1
    models = command("connection", "models", "--profile", profile)
    assert models["total"] == 2
    first = models["items"][0]
    assert first["medianSeconds"] == 6 and first["medianOutputTokens"] == 311
    assert first["sampled"] == first["timed"] == 2 and first["reportingOutput"] == 1
    assert first["recentSampleID"] == records[0]["id"]
    unknown = command("connection", "models", "--profile", missing)["items"][0]
    assert "medianSeconds" not in unknown and "medianOutputTokens" not in unknown
    assert "medianSeconds" not in command("connection", "models", "--profile", profile, "--length", "from2000")["items"][0]
    details = command("connection", "attempts", "--profile", profile, "--filter", "timed", "--length", "under500")
    assert details["total"] == 1 and details["items"][0]["id"] == first["recentSampleID"]
    assert command("connection", "attempts", "--profile", profile, "--model", "auto")["total"] == 1
    assert private not in json.dumps([history, models, details])
    for action, options in [("history", ["--role", "typo"]), ("models", []),
                            ("attempts", ["--profile", "bad"]), ("history", ["--length", "long"])]:
        command("connection", action, *options, fails=True)
    for modern in [False, True]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "history", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            catalog = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            for action, arguments in [("history", {"task": task}), ("models", {"profile": profile}),
                                      ("attempts", {"profile": profile, "filter": "failed"})]:
                name = "daymark_connection_" + action
                assert catalog[name]["annotations"]["readOnlyHint"]
                payload = pipe.ask("tools/call", {"name": name, "arguments": arguments}, modern=modern)
                assert private not in json.dumps(payload)
                row = payload["result"]["structuredContent"]["items"][0]
                if action == "history":
                    assert row == summary
                if action == "models":
                    assert row == first
                if action == "attempts":
                    assert row["id"] == summary["latestFailureID"] and "seconds" not in row
    with sqlite3.connect(path) as db:
        assert before == db.execute("SELECT * FROM records ORDER BY seq").fetchall()
    print("Connection outcomes, timing cohorts, missing data and both read-only MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-connections-") as folder:
        path = pathlib.Path(folder) / "fixture.sqlite"
        os.environ["DAYMARK_DATABASE"] = str(path)
        check(path)
