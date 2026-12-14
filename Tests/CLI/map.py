"""Follow typed paths and check the data boundary in both MCP revisions."""
import json
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp

def check():
    project = command("project", "add", "--name", "Day trip")
    item = command("task", "add", "--title", "Plan the route", "--project", project["id"])
    original = command("note", "add", "--title", "Field notes", "--body", "PERSONAL-BODY", "--task", item["id"])
    goal = command("research", "add", "--json", "-", stdin={"title": "Which ferry?", "sources": [original["id"]]})
    route = dict(kind="question", id=goal["id"], targetKind="project", target=project["id"])
    result = command("map", "route", "--json", "-", stdin=route)
    assert result["found"] and [step["label"] for step in result["steps"]] == ["Reads from", "Attached to", "In project"]
    assert "PERSONAL-BODY" not in json.dumps(result)
    assert result["items"][1]["address"] == "daymark://note/" + original["id"].lower()
    assert not command("map", "route", "--json", "-", stdin=dict(route, hops=2))["found"]
    assert not command("map", "route", "--json", "-", stdin=dict(route, through=["task"]))["found"]
    assert command("map", "route", "--json", "-", stdin=dict(route, through=["task","note"]))["found"]
    command("map", "route", "--json", "-", stdin=dict(route, through=["other"]), fails=True)
    command("map", "around", "--kind", "note", "--id", project["id"], fails=True)
    neighbors = command("map", "around", "--kind", "task", "--id", item["id"], "--filter", "note")
    assert neighbors["root"]["neighbors"] == 2 and neighbors["total"] == 1
    assert neighbors["items"][0]["relationships"][0]["direction"] == "incoming"
    assert command("map", "find", "--query", "ferry")["items"][0]["kind"] == "question"
    assert command("map", "find", "--connected", "true", "--limit", "1")["nextOffset"] == 1
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "map", "version": "1"},
                                         "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            for key in ("find", "around", "route"):
                assert tools["daymark_map_"+key]["annotations"]["readOnlyHint"]
            call = {"name": "daymark_map_route", "arguments": route}
            page = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
            assert page == result
    print("Cross-workspace links, typed shortest routes, bounded responses and both read-only MCP revisions passed.")

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-map-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
