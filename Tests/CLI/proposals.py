"""Proposal-only access, typed packets and replay protection across MCP versions."""
import json
import os
import pathlib
import tempfile
import uuid
from integration import command, mcp, LEGACY


def key():
    return str(uuid.uuid4())


def check():
    task = command("task", "add", "--title", "PRIVATE TASK", "--notes", "PRIVATE NOTES")
    note = command("note", "add", "--title", "PRIVATE NOTE", "--body", "CONFIDENTIAL")
    rows = [
        {"key": "studio", "action": "createProject", "title": "Studio"},
        {"key": "first", "action": "createTask", "title": "인쇄소 검토", "day": "2027-03-15",
         "time": "09:30", "duration": 20, "priority": 1, "tags": ["print"], "project": "studio"},
        {"key": "second", "action": "editTask", "id": task["id"], "ifVersion": task["version"],
         "duration": 40, "after": ["first"], "deadline": "2027-03-17"},
        {"key": "append", "action": "appendNote", "id": note["id"], "ifVersion": note["version"],
         "text": "NEW PRIVATE PARAGRAPH"},
    ]
    packet = {"requestID": key(), "title": "Plan the handoff", "reason": "Discuss before printing.",
              "author": "Test assistant", "changes": rows}
    preview = command("proposal", "preview", "--json", "-", stdin=packet)
    assert preview["preview"] and not preview["saved"] and preview["state"] == "pending"
    assert command("proposal", "list")["total"] == 0
    for invalid in [
        [], rows * 6, rows[:1] * 2, [dict(rows[1], key="X")], rows[1:], [dict(rows[0], day="2027-01-01")],
        [dict(rows[1], duration=True)], [dict(rows[2], ifVersion="stale")],
        [dict(rows[2], after=[], deadline="2027-02-30")], [dict(rows[2], after=[], day="next week")],
        [dict(rows[2], after=[], override=True)], [dict(rows[3], text=None)],
        [dict(rows[3], text="q" * 4001)], [dict(rows[3], action="deleteNote")],
        [dict(rows[0], title="Report\u202eexe")], [dict(rows[3], text="bad\u0000text")],
        [dict(rows[1], project=key(), time="24:01")], [dict(rows[3], text="")],
        [dict(rows[3], id="wrong")], [rows[2], rows[1]], [rows[3], dict(rows[3], key="more")],
    ]:
        command("proposal", "submit", "--json", "-", stdin=dict(packet, changes=invalid), fails=True)
    assert command("proposal", "list")["total"] == 0
    first = command("proposal", "submit", "--json", "-", stdin=packet)
    assert first["id"].lower() == packet["requestID"] and not first["authorVerified"] and first["saved"]
    assert first["changeCount"] == 4 and first["needsReview"] and first["conflicts"] == first["appliedCount"] == 0
    assert first["changes"][1]["requires"] == ["studio"] and first["changes"][2]["requires"] == ["first"]
    assert command("proposal", "submit", "--json", "-", stdin=packet) == first
    command("proposal", "submit", "--json", "-", stdin=dict(packet, reason="changed"), fails=True)
    command("proposal", "apply", "--id", packet["requestID"], fails=True)
    command("proposal", "undo", "--id", packet["requestID"], fails=True)
    assert command("proposal", "show", "--id", packet["requestID"]) == first
    assert command("proposal", "list", "--state", "applied")["total"] == 0
    assert "PRIVATE" not in json.dumps(first) and "CONFIDENTIAL" not in json.dumps(first)
    assert "인쇄소" not in json.dumps(first, ensure_ascii=False)
    assert task["id"] not in json.dumps(first) and note["id"] not in json.dumps(first)
    command("mcp", "--propose", "--allow-models", fails=True)
    command("mcp", "--propose", "--write", fails=True)
    for modern in [False, True]:
        default = {}
        for flags in [(), ("--propose",), ("--write",)]:
            with mcp(*flags) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "proposals", "version": "1"},
                                            "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)

                def call(tool, data):
                    return pipe.ask("tools/call", {"name": "daymark_" + tool, "arguments": data}, modern=modern)

                tools = {x["name"]: x for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_proposal_preview"]["annotations"]["readOnlyHint"]
                schema = tools["daymark_proposal_preview"]["inputSchema"]["properties"]["changes"]
                assert schema["type"] == "array" and schema["items"]["type"] == "object"
                assert schema["items"]["additionalProperties"] is False and schema["maxItems"] == 20
                assert "daymark_proposal_apply" not in tools and "daymark_proposal_decline" not in tools
                assert call("proposal_apply", {"id": first["id"]})["error"]["code"] == -32602
                assert call("proposal_undo", {"id": first["id"]})["error"]["code"] == -32602
                proposal = dict(packet, requestID=key())
                if not flags:
                    default = set(tools)
                    assert "daymark_proposal_submit" not in tools
                    assert call("proposal_submit", proposal)["error"]["code"] == -32602
                else:
                    if flags == ("--propose",):
                        assert set(tools) == default | {"daymark_proposal_submit"}
                        assert call("task_add", {"title": "forbidden"})["error"]["code"] == -32602
                        assert call("agent_run", {})["error"]["code"] == -32602
                    assert not tools["daymark_proposal_submit"]["annotations"]["readOnlyHint"]
                    assert call("proposal_submit", dict(proposal, changes=[dict(rows[0], path="/")]))["result"]["isError"]
                    result = call("proposal_submit", proposal)["result"]["structuredContent"]
                    assert result["needsReview"] and result["saved"]
                    assert result == call("proposal_show", {"id": result["id"]})["result"]["structuredContent"]
    assert command("proposal", "list", "--limit", "2")["nextOffset"] == 2
    assert command("proposal", "list", "--state", "pending")["total"] == 5
    assert command("task", "list")["total"] == 1
    assert command("task", "show", "--id", task["id"])["version"] == task["version"]
    assert command("note", "show", "--id", note["id"])["version"] == note["version"]
    assert command("project", "list")["total"] == 0
    command("task", "update", "--id", task["id"], "--priority", "2")
    changed = command("proposal", "show", "--id", first["id"])
    assert changed["conflicts"] == 1 and changed["changes"][2]["conflict"]
    assert command("proposal", "preview", "--json", "-", stdin=packet) == dict(changed, preview=True)
    command("proposal", "submit", "--json", "-", stdin=dict(packet, requestID=key()), fails=True)
    print("Proposal-only access, typed validation, replay, source privacy, stale versions and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-proposals-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
