"""Dependency map from reviewed outline, shared ancestors and MCP."""
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp

def check():
    values = {"name": "포스터", "text": "Ready [15m]\nLeft [10m] [after 1]\nRight [25m] [after 1]\nDone [5m] [after 2,3]"}
    draft = command("outline", "preview", "--json", "-", stdin=values)
    ids = [row["id"] for row in command("outline", "apply", "--json", "-", stdin=dict(values, digest=draft["digest"]))["tasks"]]
    result = command("path", "show", "--id", ids[-1])
    assert result["openTasks"] == 4 and result["stages"] == 3 and result["readyCount"] == 1
    assert result["openMinutes"] == 55 and result["longestMinutes"] == 45 and result["completeLinks"]
    rows = command("path", "show", "--id", ids[-1], "--view", "chain")
    assert [item["id"] for item in rows["items"]] == [ids[0], ids[2], ids[3]]
    assert command("path", "show", "--id", ids[-1], "--view", "ready")["items"][0]["id"] == ids[0]
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "path", "version": "1"},
                                         "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert tools["daymark_path_show"]["annotations"]["readOnlyHint"]
            call = {"name": "daymark_path_show", "arguments": {"id": ids[-1], "view": "chain", "limit": 1, "offset": 1}}
            page = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
            assert page["total"] == 3 and page["nextOffset"] == 2 and page["items"][0]["id"] == ids[2]
    print("Prerequisite map, shared effort, stages, weighted chain and read-only MCP passed.")

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-path-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
