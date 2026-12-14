"""Isolated anchored proposals, privacy, source drift and both MCP revisions."""
import os
import pathlib
import tempfile

from integration import LEGACY, command, mcp


def check():
    def call(operation, fails=False, **params):
        return command("rehearsal", operation, "--json", "-", stdin=params, fails=fails)

    note = command("note", "add", "--title", "Private title", "--body", "We chose 연필 ✏️ for the print.")
    citation = command("graph", "recall", "--query", "연필")["items"][0]["citation"]
    params = dict(anchor=citation["anchor"], deck="Print", blank="연필 ✏️")
    for extra in ({"blank": "absent"}, {"question": "Which tool?"}, {"blank": "✏"}, {"deck": "x"*65},
                  {"answer": "Your guess"}, {"anchor": citation["anchor"][:-2]}):
        call("propose", fails=True, **{**params, **extra})
    assert call("list")["total"] == 0
    proposed = call("propose", **params)
    assert proposed["scope"] == "proposals" and proposed["pendingApproval"] and "due" not in proposed
    ident = proposed["id"]
    assert proposed["front"] == "We chose _____ for the print."
    assert call("show", id=ident) == call("propose", **params)
    assert call("list", scope="due")["total"] == call("list", query="연필")["total"] == 0
    assert call("list", scope="proposals", deck="Print")["items"] == [proposed]
    assert call("list", scope="proposals", deck="Other")["items"] == []
    call("list", scope="ready", fails=True)
    call("show", id=ident, section="approval", fails=True)
    assert "연필" not in str(proposed) and "Private title" not in str(proposed)
    revealed = call("show", id=ident, section="answer")
    assert revealed["answer"] == "연필 ✏️" and revealed["passage"]["noteID"] == note["id"]
    assert call("show", id=ident, section="history")["items"] == []
    assert call("log", day="2026-03-08", rating="again") == {"day": "2026-03-08", "items": [], "total": 0}
    call("log", day="2026-02-30", fails=True)
    call("log", rating="invalid", fails=True)
    for modern in (False, True):
        for write in (False, True):
            with mcp(*(["--write"] if write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY,
                             "clientInfo": {"name": "rehearsal", "version": "1"}, "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {v["name"]: v for v in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                for name in ("list", "show", "log"):
                    assert tools["daymark_rehearsal_" + name]["annotations"]["readOnlyHint"]
                assert ("daymark_rehearsal_propose" in tools) == write
                assert not {"daymark_rehearsal_approve", "daymark_rehearsal_rate"} & set(tools)

                def invoke(operation, **args):
                    request = {"name": "daymark_rehearsal_" + operation, "arguments": args}
                    return pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"]
                assert invoke("show", id=ident) == proposed
                assert invoke("show", id=ident, section="answer") == revealed
                assert not invoke("list", scope="due")["items"]
                assert invoke("log", day="today")["total"] == 0
                if write:
                    assert invoke("propose", **params) == proposed
                    manual = invoke("propose", anchor=citation["anchor"], question="Which tool?", deck="Print")
                    assert invoke("show", id=manual["id"], section="answer")["answer"] == citation["quote"]
    assert call("list", limit=1)["nextOffset"] == 1
    assert len(call("list", offset=1)["items"]) == 1
    command("note", "update", "--id", note["id"], "--body", "Changed.")
    call("propose", **params, fails=True)
    assert call("list", scope="checkSource")["total"] == 2 and call("list", scope="proposals")["total"] == 0
    assert call("show", id=ident)["source"] == "changed"
    print("Rehearsal proposals, source checks, answer privacy and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-rehearsal-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(folder) / "test.sqlite")
        check()
