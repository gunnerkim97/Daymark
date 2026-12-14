"""Two independent local clients with an explicit, synthetic desktop receipt."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from integration import command, mcp, LEGACY


def check():
    run = command("agent", "begin", "--title", "Check the proof", "--agent", "Layout", "--questions", "true")
    other = command("agent", "begin", "--title", "Check the cover", "--agent", "Cover")
    command("question", "ask", "--run", other["id"], "--message", "Text?", "--sequence", "1", fails=True)
    ask = ("question", "ask", "--run", run["id"], "--message", "Private question?", "--sequence", "1")
    question = command(*ask)
    assert question == command(*ask)
    assert command("question", "counts") == {"groups": 1, "waiting": 1, "uncollected": 0, "collected": 0}
    poll = ("question", "poll", "--run", run["id"], "--id", question["id"])
    assert command(*poll)["state"] == "waiting"
    command("question", "poll", "--run", other["id"], "--id", question["id"], "--receive", "true", fails=True)
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        data = json.loads(db.execute("SELECT json FROM records WHERE kind='workerQuestion' AND id=?", (question["id"],)).fetchone()[0])
        data["reply"] = {"batchID": str(uuid.uuid4()).upper(), "sent": "2026-11-01T07:00:00Z",
                         "text": "Private reply", "recipientCount": 1}
        db.execute("UPDATE records SET json=? WHERE kind='workerQuestion' AND id=?", (json.dumps(data), question["id"]))
    assert "answer" not in command(*poll)
    assert command(*poll)["state"] == "answered"
    receipt = command(*poll, "--receive", "true")
    assert receipt["answer"] == "Private reply" and receipt["state"] == "collected"
    assert receipt == command(*poll, "--receive", "true")
    status = command("agent", "show", "--id", run["id"])
    assert "Private" not in str(status) and status["status"] == "awaitingWorker"
    assert "Private" not in str(command(*poll))
    for modern in [True, False]:
        with mcp("--write") as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "questions", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {x["name"] for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {x for x in names if x.startswith("daymark_question_")} == {"daymark_question_counts"}
            request = {"name": "daymark_question_counts", "arguments": {}}
            assert pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"]["collected"] == 1
    assert command("agent", "report", "--id", run["id"], "--sequence", "2", "--summary", "Finished.",
                   "--status", "completed")["status"] == "completed"
    print("Opted-in local questions, idempotent delivery and counts-only MCP passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-questions-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
