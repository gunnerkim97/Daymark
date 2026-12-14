"""Read-only category changes from a synthetic backup receipt in both MCP revisions."""
import hashlib
import json
import os
import pathlib
import sqlite3
import tempfile

from integration import command, mcp, LEGACY


def check(root):
    db = root / "Private database.sqlite"
    os.environ["DAYMARK_DATABASE"] = str(db)
    empty = command("workspace", "backup")
    assert empty == {"receipt": "absent", "fileRechecked": False, "categories": []}
    secret = "Private work from the old account"
    task = command("task", "add", "--title", secret)
    initial = command("workspace", "backup")
    assert initial["categories"] == [{"category": "tasks", "workspaceRows": 1, "importCategory": "Tasks"}]
    assert "changedCategories" not in initial

    # Build the same path-free, aggregate receipt format as the native writer.
    fingerprint = hashlib.sha256()
    with sqlite3.connect(db) as conn:
        values = conn.execute("SELECT kind,id,json FROM records WHERE kind='task'").fetchone()
        for part in values:
            encoded = part.encode()
            fingerprint.update(len(encoded).to_bytes(4, "big") + encoded)
    key = hashlib.sha256(db.name.encode()).hexdigest()[:24]
    metadata = root / (".daymark-backup-" + key + ".json")
    receipt = {"version": 1, "digest": "a" * 64, "bytes": 16384, "verifiedAt": "2026-01-01T00:00:00Z",
               "testedRecords": 1, "inventory": {"entries": ["tasks", {"count": 1, "digest": fingerprint.hexdigest()}]}}
    metadata.write_text(json.dumps(receipt))
    same = command("workspace", "backup")
    assert same["receipt"] == "tested" and same["changedCategories"] == []
    assert same["verifiedAt"] == receipt["verifiedAt"] and same["testedRecords"] == 1

    command("task", "update", "--id", task["id"], "--title", "Updated " + secret)
    project = command("project", "add", "--name", secret)
    with sqlite3.connect(db) as conn:
        before = conn.execute("SELECT * FROM records ORDER BY seq").fetchall()
    expected = command("workspace", "backup")
    assert set(expected["changedCategories"]) == {"tasks", "projects"}
    assert expected["categories"][0] == {"category": "tasks", "importCategory": "Tasks",
                                         "workspaceRows": 1, "backupRows": 1, "changed": True}
    assert expected["categories"][1]["backupRows"] == 0 and not expected["fileRechecked"]
    command("workspace", "backup", "--file", str(db), fails=True)
    blocked = [task["id"], project["id"], db.name, str(root), secret, receipt["digest"], fingerprint.hexdigest()]
    for modern in [False, True]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "backup", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            name = "daymark_workspace_backup"
            assert tools[name]["annotations"]["readOnlyHint"]
            assert tools[name]["inputSchema"]["properties"] == {}
            response = pipe.ask("tools/call", {"name": name, "arguments": {}}, modern=modern)
            assert response["result"]["structuredContent"] == expected
            assert all(value not in json.dumps(response) for value in blocked)
    with sqlite3.connect(db) as conn:
        assert conn.execute("SELECT * FROM records ORDER BY seq").fetchall() == before
    assert json.loads(metadata.read_text()) == receipt

    del receipt["testedRecords"]
    metadata.write_text(json.dumps(receipt))
    large = command("workspace", "backup")
    assert large["receipt"] == "databaseOnly" and "testedRecords" not in large
    metadata.write_text(secret)
    issue = command("workspace", "backup", fails=True)
    assert all(value not in issue for value in blocked)
    print("Backup receipt changes, read-only checks, metadata privacy and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-backup-") as scratch:
        check(pathlib.Path(scratch))
