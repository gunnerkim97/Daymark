"""Reviewed, source-linked changes. Runs against a disposable local store."""
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp

def together(data):
    return command("decision", "preview", "--json", "-", stdin=data)

def save(data, review, **options):
    return command("decision", "record", "--json", "-", stdin=dict(data, id=review["id"], digest=review["digest"]), **options)

def check():
    seed = command("note", "add", "--title", "종이 샘플", "--body", "Proof 3 is darker.")
    values = dict(topic="Print run", title="Choose uncoated stock", rationale="Less glare", sources=[seed["id"]], review="today")
    preview = together(values)
    assert preview["number"] == 1 and preview["sourceTitles"] == [seed["title"]]
    assert command("decision", "list")["total"] == 0
    save(dict(values, title="Edited"), preview, fails=True)
    command("note", "update", "--id", seed["id"], "--body", "Proof 4")
    save(values, preview, fails=True)
    review = together(values)
    chosen = save(values, review)
    assert chosen["id"] == review["id"]
    save(values, review, fails=True)
    assert command("decision", "list", "--view", "due")["items"][0]["title"] == values["title"]
    command("note", "update", "--id", chosen["id"], "--title", "Changed", fails=True)
    follow = dict(topic=values["topic"], title="Choose recycled paper", rationale="In stock", previous=chosen["id"])
    new = save(follow, together(follow))
    command("note", "update", "--id", seed["id"], "--title", "Later sample")
    old = command("decision", "show", "--id", chosen["id"])
    assert old["state"] == "replaced" and old["evidence"][0]["status"] == "changed"
    assert old["history"]["items"][0]["id"] == new["id"]
    assert not command("decision", "list", "--view", "due")["items"]
    assert command("decision", "list", "--query", "recyc")["total"] == 1
    assert command("decision", "list", "--view", "all", "--limit", "1")["nextOffset"] == 1
    for modern in (False, True):
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "decisions", "version": "1"},
                                         "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert tools["daymark_decision_show"]["annotations"]["readOnlyHint"]
            assert "daymark_decision_record" not in tools
            call = {"name": "daymark_decision_show", "arguments": {"id": chosen["id"]}}
            page = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
            assert page["state"] == "replaced" and page["history"]["total"] == 2
    retire = dict(follow, title="Stop printing", previous=new["id"], retire=True)
    save(retire, together(retire))
    assert command("decision", "list")["total"] == 0
    assert command("decision", "list", "--view", "retired")["total"] == 1
    print("Reviewed decisions, changes in cited notes, revision history and read-only MCP passed.")

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-decisions-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
