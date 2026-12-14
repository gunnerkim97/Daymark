"""Shared board coordinates, guarded edits and current linked record projections."""
import os
import pathlib
import tempfile
import uuid
from integration import command, mcp, LEGACY


def check():
    task = command("task", "add", "--title", "Make a proof", "--notes", "PRIVATE TASK BODY")
    board = command("canvas", "add", "--title", "표지 디자인")
    assert board["cardCount"] == 0
    board_id = {"id": board["id"]}

    def edit(operation, value, fails=False, **fields):
        args = dict(board_id, ifVersion=value["version"], **fields)
        return command("canvas", operation, "--json", "-", stdin=args, fails=fails)

    linked = edit("place", board, kind="task", record=task["id"], x=-280, y=0)
    edit("place", board, kind="sticky", text="Stale edit", fails=True)
    edit("place", linked, kind="note", record=str(uuid.uuid4()), fails=True)
    edit("place", linked, kind="task", record=task["id"], fails=True)
    edit("place", linked, kind="sticky", text="Half position", x=1, fails=True)
    edit("place", linked, kind="task", text="This must fail", record=task["id"], fails=True)
    command("canvas", "move", "--id", linked["id"], "--card", linked["card"], "--x", "10", "--y", "45", fails=True)
    sticky = edit("place", linked, kind="sticky", text="Try a warmer background", ink="rose")
    moved = edit("move", sticky, card=sticky["card"], x=72, y=16)
    edit("move", moved, card=sticky["card"], x=12001, y=75, fails=True)
    arrow = edit("connect", moved, **{"from": linked["card"], "to": sticky["card"], "label": "Consider"})
    edit("connect", arrow, fails=True, **{"from": sticky["card"], "to": linked["card"]})
    edit("edit", arrow, card=linked["card"], text="Do not overwrite the source", fails=True)
    revised = edit("edit", arrow, card=sticky["card"], text="한 장만 테스트", ink="sky")
    current = edit("remember", revised, name="First attempt")
    assert current["savedVersions"] == 1
    command("task", "update", "--id", task["id"], "--title", "Proof sent")
    command("task", "complete", "--id", task["id"])
    view = command("canvas", "show", "--id", board["id"])
    assert view["version"] == current["version"]
    assert view["cardCount"] == 2 and view["arrowCount"] == 1
    assert view["arrows"][0]["label"] == "Consider"
    assert view["cards"][0]["title"] == "Proof sent" and view["cards"][0]["completed"]
    assert view["cards"][1]["text"] == "한 장만 테스트" and view["cards"][1]["x"] == 72
    assert "PRIVATE TASK BODY" not in str(view)
    assert "warmer" not in str(view)
    assert command("canvas", "list", "--query", "디자인")["total"] == 1
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "canvas", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {x["name"]: x for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert tools["daymark_canvas_show"]["annotations"]["readOnlyHint"]
            assert not any(name.startswith("daymark_canvas_") and name not in ["daymark_canvas_list", "daymark_canvas_show"]
                           for name in tools)
            result = pipe.ask("tools/call", {"name": "daymark_canvas_show", "arguments": board_id}, modern=modern)
            assert result["result"]["structuredContent"] == view

    with mcp("--write") as pipe:
        call = {"name": "daymark_canvas_remove", "arguments": dict(board_id, ifVersion=current["version"], card=linked["card"])}
        assert pipe.ask("tools/call", call)["result"]["structuredContent"]["cardCount"] == 1
        assert pipe.ask("tools/call", call)["result"]["isError"]
    assert command("canvas", "show", "--id", board["id"])["arrowCount"] == 0
    assert command("task", "show", "--id", task["id"])["title"] == "Proof sent"
    print("Canvas links, positions, labeled arrows, stale edits, source privacy and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-canvas-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
