"""Only the already masked run crosses the agent CLI and read-only MCP."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from integration import command, mcp, LEGACY


def check():
    assert command("agent", "list")["items"] == []
    identity = str(uuid.uuid4()).upper()
    marker = "⟦ABCDEF123456-1⟧"
    fixture = {
        "id": identity, "title": "Masked draft", "agent": "Studio",
        "provider": "omlx", "role": "writer", "noteIDs": [], "model": "example",
        "createdAt": "2026-03-17T11:41:55Z", "updatedAt": "2026-03-17T11:42:09Z",
        "status": "completed", "summary": "Masked reply received", "maskedDraft": True,
        "prompt": "Please rewrite " + marker, "output": "Hello " + marker, "sequence": 0,
        "fingerprint": "private-check", "ownerProcessID": 1, "usage": {"inputTokens": 31, "outputTokens": 10}
    }
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT INTO records(kind,id,json) VALUES(?,?,?)", ("agentRun", identity, json.dumps(fixture)))
    row = command("agent", "list")["items"][0]
    assert row["maskedDraft"] and "prompt" not in row and "output" not in row
    result = command("agent", "show", "--id", identity)
    assert result["prompt"] == fixture["prompt"] and result["output"] == fixture["output"]
    assert result["usage"]["inputTokens"] == 31 and result["usage"]["outputTokens"] == 10
    assert "fingerprint" not in result and "ownerProcessID" not in result
    assert "source" not in result and "mapping" not in result and "original" not in result
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "drafts", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {x["name"] for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert not any(x.startswith(("daymark_draft_", "daymark_private_draft_")) for x in names)
            request = {"name": "daymark_agent_show", "arguments": {"id": identity}}
            assert pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"] == result
    print("Masked draft history, usage and no restoration tools in both read-only MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-masked-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "fixture.sqlite")
        check()
