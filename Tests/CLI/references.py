"""Review title collisions and explicit destinations with two local MCP versions."""
import json
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp


def check():
    a = command("note", "add", "--title", "Proof", "--body", "PRIVATE first")
    b = command("note", "add", "--title", "PROOF", "--body", "PRIVATE second")
    source = command("note", "add", "--title", "편집 기록",
                     "--body", "PRIVATE\n📚 [[Proof]] and [[ proof ]] next to [[발행]].")
    key = source["id"]
    args = {"note": key, "title": "Proof", "target": b["id"]}
    audit = command("graph", "audit", "--note", key, "--limit", "1")
    assert audit["total"] == 2 and audit["nextOffset"] == 1
    assert command("graph", "audit", "--offset", "1")["items"][0]["state"] == "missing"
    row = audit["items"][0]
    assert row["matches"] == 2 and row["state"] == "ambiguous" and row["occurrences"] == 2
    assert row["line"] == 2 and row["range"] == dict(location=11, length=9)
    assert {x["id"] for x in row["candidates"]} == {a["id"], b["id"]}
    command("graph", "audit", "--note", a["id"], "--limit", "100", fails=True)
    command("graph", "review", "--json", "-", stdin=dict(args, title="unknown"), fails=True)
    command("graph", "review", "--json", "-", stdin=dict(args, target=key), fails=True)
    command("graph", "review", "--json", "-", stdin=dict(args, target="auto"), fails=True)
    review = command("graph", "review", "--json", "-", stdin=args)
    assert review["before"] == "ambiguous" and review["after"] == "chosen"
    assert review["destination"]["id"] == b["id"] and not review["changesText"]
    assert "PRIVATE" not in json.dumps([audit, review])
    command("graph", "resolve", "--json", "-", stdin=args, fails=True)
    command("graph", "resolve", "--json", "-", stdin=dict(args, target=a["id"], digest=review["digest"]), fails=True)
    command("note", "update", "--id", b["id"], "--body", "PRIVATE revised")
    command("graph", "resolve", "--json", "-", stdin=dict(args, digest=review["digest"]), fails=True)
    assert command("note", "show", "--id", key)["version"] == source["version"]
    for modern in (False, True):
        for write in (False, True):
            with mcp(*(["--write"] if write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "review", "version": "1"},
                                            "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {r["name"]: r for r in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert ("daymark_graph_resolve" in tools) == write
                assert tools["daymark_graph_audit"]["annotations"]["readOnlyHint"]
                assert tools["daymark_graph_review"]["annotations"]["readOnlyHint"]

                def tool(name, values):
                    call = {"name": "daymark_graph_" + name, "arguments": values}
                    return pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]

                assert tool("audit", {"query": "편집", "state": "ambiguous"})["total"] == 1
                fresh = tool("review", args)
                assert fresh["digest"] != review["digest"] and fresh["destination"]["id"] == b["id"]
                if write:
                    apply = dict(args, digest=fresh["digest"])
                    result = tool("resolve", apply)
                    assert result["applied"] and not result["changesText"]
                    command("graph", "resolve", "--json", "-", stdin=apply, fails=True)
                    assert tool("audit", {"state": "chosen"})["items"][0]["choice"] == b["id"]
                    graph = command("graph", "related", "--id", key, "--suggestions", "false")
                    assert graph["total"] == 1 and graph["items"][0]["id"] == b["id"]
                    assert command("note", "show", "--id", key)["body"] == source["body"]
                    auto = dict(args, target="auto")
                    undo = tool("review", auto)
                    assert undo["after"] == "ambiguous"
                    assert tool("resolve", dict(auto, digest=undo["digest"]))["applied"]
    manual = dict(args, title="발행", target=a["id"])
    pin = command("graph", "review", "--json", "-", stdin=manual)
    command("graph", "resolve", "--json", "-", stdin=dict(manual, digest=pin["digest"]))
    command("note", "update", "--id", a["id"], "--title", "Published")
    assert command("graph", "audit", "--state", "chosen")["items"][0]["destination"]["title"] == "Published"
    command("note", "update", "--id", key, "--body", "No reference left")
    assert "referenceChoices" not in command("note", "show", "--id", key)
    assert command("graph", "audit", "--state", "all")["total"] == 0
    print("Reference previews, stale writes, explicit destinations, source privacy and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-references-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(folder) / "workspace.sqlite")
        check()
