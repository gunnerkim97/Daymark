"""Agenda previews only read explicit sources. Test both MCP revisions offline."""
import json
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp


def check():
    project = command("project", "add", "--name", "Book", "--details", "PRIVATE")
    task = command("task", "add", "--title", "Check proof", "--notes", "PRIVATE", "--project", project["id"])
    note = command("note", "add", "--title", "견적", "--body", "PRIVATE")
    values = dict(topic="Binding", title="Use stitched binding", rationale="PRIVATE")
    proposal = command("decision", "preview", "--json", "-", stdin=values)
    choice = command("decision", "record", "--json", "-",
                     stdin=dict(values, id=proposal["id"], digest=proposal["digest"]))
    inputs = dict(question="Print this week?", minutes=37, project=project["id"], tasks=[task["id"]],
                  links=[note["id"], choice["id"]])
    args = ("meeting", "prepare", "--json", "-")
    result = command(*args, stdin=inputs)
    assert sum(row["minutes"] for row in result["slots"]) == 37
    assert inputs["question"] in result["agenda"] and "PRIVATE" not in json.dumps(result)
    assert result["links"][0]["title"] == "견적"
    assert result["links"][1]["kind"] == "decision" and result["links"][1]["version"] == 1
    assert result["tasks"][0]["id"] == task["id"] and result["project"]["id"] == project["id"]
    assert command("meeting", "prepare", "--question", "Which stock?")["minutes"] == 30
    for bad in [dict(tasks=[task["id"]] * 2), dict(links=["bad"]), dict(minutes=181), dict(question=" "),
                dict(project=task["id"]), dict(calendar="irrelevant")]:
        command(*args, stdin={**inputs, **bad}, fails=True)
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "prep", "version": "1"},
                                         "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            key = "daymark_meeting_prepare"
            assert tools[key]["annotations"]["readOnlyHint"] and "daymark_meeting_add" not in tools
            assert tools[key]["inputSchema"]["required"] == ["question"]
            call = {"name": key, "arguments": inputs}
            assert pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"] == result
    assert command("note", "list")["total"] == 2
    assert command("task", "show", "--id", task["id"])["version"] == task["version"]
    command("task", "complete", "--id", task["id"])
    command(*args, stdin=inputs, fails=True)
    print("Timed agendas, explicit references and read-only meeting preparation passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-prep-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
