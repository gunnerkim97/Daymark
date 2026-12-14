"""Workshop exposes three counts. Tools cannot open notes or run recipes."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from integration import command, mcp, LEGACY


def check():
    assert command("workshop", "status") == {"recipes": 0, "batches": 0, "approvals": 0}

    def put(kind, data):
        with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
            db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                       (kind, data["id"], json.dumps(data)))

    def uid():
        return str(uuid.uuid4()).upper()

    prefs = {"id": uid(), "disabled": []}
    recipe = {"id": uid(), "name": "Secret name", "automatic": False, "noteIDs": [uid()],
              "tag": "Private", "extraction": "actions", "marker": "TODO:", "branches": [],
              "includeUnmatched": True, "fallback": {"minutes": 30, "priority": 0}, "copyTags": False}
    put("workshopRecipe", recipe)
    put("workshopRun", {"id": uid(), "approvedAt": "2026-11-19T10:00:00Z", "recipeID": recipe["id"],
                        "entries": [{"taskID": uid(), "sourceID": uid(), "taskVersion": 5,
                                     "fingerprint": "Never reveal this"}]})
    expected = {"recipes": 1, "batches": 1, "approvals": 1}
    assert command("workshop", "status") == expected
    for unsupported in ["list", "show", "apply", "preview", "run", "undo"]:
        command("workshop", unsupported, fails=True)
    command("workshop", "status", "--id", recipe["id"], fails=True)
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "workshop", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {tool["name"] for tool in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {name for name in names if name.startswith("daymark_workshop_")} == {"daymark_workshop_status"}
            request = {"name": "daymark_workshop_status", "arguments": {}}
            response = pipe.ask("tools/call", request, modern=modern)["result"]
            assert response["structuredContent"] == expected
            for private in [recipe["name"], recipe["id"], recipe["tag"], "Never reveal this"]:
                assert private not in json.dumps(response)
            for module in ["workshop", "library", "tasks"]:
                put("preferences", dict(prefs, disabled=[module]))
                assert pipe.ask("tools/call", request, modern=modern)["result"]["isError"]
                command("workshop", "status", fails=True)
            put("preferences", prefs)
    print("Workshop counts, scope revocation and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-workshop-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
