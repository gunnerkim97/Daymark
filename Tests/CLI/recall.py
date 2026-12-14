"""Run with python3 -B Tests/CLI/recall.py /path/to/daymarkctl."""
import os
import pathlib
import tempfile

from integration import LEGACY, command, mcp


def check():
    project = command("project", "add", "--name", "Cover")
    task = command("task", "add", "--title", "Stock", "--project", project["id"])
    peer = command("note", "add", "--title", "Café", "--body", "A spare sheet.", "--task", task["id"])
    hidden = command("note", "add", "--title", "Mail", "--body", "Do not send.")
    note = command("note", "add", "--json", "-", stdin={
        "title": "Proof", "task": task["id"], "tags": ["print"], "links": [peer["id"], hidden["id"]],
        "body": "Plan\r\n\r\n👋 일정 blue ink\r\n\r\nFold the paper."})
    args = {"query": '일정 "blue ink"', "linked": True, "project": project["id"]}
    search = command("graph", "recall", "--json", "-", stdin=args)
    assert search["total"] == search["matchingNotes"] == 1
    assert len(search["linked"]) == 1 and search["linked"][0]["citation"]["noteID"] == peer["id"]
    cite = search["items"][0]["citation"]
    assert cite["quote"] == "👋 일정 blue ink" and cite["line"] == 3
    assert cite["noteID"] == note["id"] and cite["noteLink"] == "daymark://note/" + note["id"].lower()
    verified = command("graph", "passage", "--anchor", cite["anchor"])
    assert verified["citation"] == cite and not verified["before"] and not verified["after"]
    expanded = command("graph", "passage", "--anchor", cite["anchor"], "--context", "80")
    assert expanded["before"] + cite["quote"] + expanded["after"] == note["body"]
    command("graph", "recall", "--limit", "25", "--query", "blue", fails=True)
    command("graph", "recall", "--note", note["id"], "--task", task["id"], "--query", "blue", fails=True)
    for modern in [False, True]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "recall", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            for operation, params, expected in [("recall", args, search), ("passage", {"anchor": cite["anchor"]}, verified)]:
                name = "daymark_graph_" + operation
                assert tools[name]["annotations"]["readOnlyHint"]
                result = pipe.ask("tools/call", {"name": name, "arguments": params}, modern=modern)["result"]
                assert result["structuredContent"] == expected
    command("note", "update", "--id", note["id"], "--body", "Edited.")
    command("graph", "passage", "--anchor", cite["anchor"], fails=True)
    print("Recall phrases, task and project boundaries, citation verification and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-recall-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
