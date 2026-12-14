"""Desks expose counts only with desktop approval. Tools cannot open a target."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from integration import command, mcp, LEGACY


def check():
    assert command("desk", "list") == {"items": [], "total": 0}
    desk, target, resource = [str(uuid.uuid4()).upper() for _ in range(3)]
    data = {
        "id": desk, "title": "Print day", "intent": "Private note", "tint": "blue",
        "start": {"kind": "task", "id": target},
        "resources": [{"id": resource, "kind": "website", "title": "Private site",
                       "address": "https://example.org/private"}], "discloseSummary": False}

    def share(allowed):
        data["discloseSummary"] = allowed
        with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
            db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                       ("workDesk", desk, json.dumps(data)))

    show = ("desk", "show", "--id", desk)
    share(False)
    assert command("desk", "list")["items"] == []
    command(*show, fails=True)
    command("desk", "open", "--id", desk, fails=True)
    share(True)
    output = {"title": "Print day", "id": desk, "hasLayout": False, "hasDestination": True,
              "documents": 0, "websites": 1, "folders": 0}
    assert command("desk", "list") == {"items": [output], "total": 1}
    assert command(*show) == output
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "desk", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {x["name"] for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {x for x in names if x.startswith("daymark_desk_")} == {"daymark_desk_list", "daymark_desk_show"}
            request = {"name": "daymark_desk_show", "arguments": {"id": desk}}
            assert pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"] == output
            share(False)
            assert pipe.ask("tools/call", request, modern=modern)["result"]["isError"]
            share(True)
    print("Desk summary, revocation and both read-only MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-desks-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
