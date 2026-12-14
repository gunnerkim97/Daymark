"""Bookmark, inspect and restore context for one task across independent clients."""
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp


def check():
    project = command("project", "add", "--name", "Studio")
    task = command("task", "add", "--json", "-", stdin={
        "title": "Finish essay", "project": project["id"], "day": "2040-04-26", "time": "13:40", "steps": ["Confirm caption", "Write final paragraph"], "notes": "private plans"})
    task_id = task["id"]
    step_id = task["steps"][1]["id"]
    prompt = command("note", "add", "--title", "Interview", "--body", "private excerpt")
    show = lambda: command("handoff", "show", "--task", task_id)
    first = show()
    assert not first["bookmarked"]
    save = dict(task=task_id, next="사진 설명 마무리", step=step_id, notes=[prompt["id"]], ifVersion=first["version"])
    for invalid in [dict(next="x" * 361), dict(notes=[prompt["id"], prompt["id"]]), dict(step=task_id),
                    dict(questions=[task_id]), dict(ifVersion="old")]:
        command("handoff", "save", "--json", "-", stdin=dict(save, **invalid), fails=True)
    assert not show()["bookmarked"]
    after = command("handoff", "save", "--json", "-", stdin=save)
    assert after["bookmarked"] and after["stepTitle"] == "Write final paragraph"
    assert after["links"][0]["id"] == prompt["id"] and not after["links"][0]["changed"]
    assert "private" not in str(after) and "private" not in str(command("handoff", "list"))
    command("handoff", "save", "--json", "-", stdin=save, fails=True)
    assert show() == after
    original_zone = os.environ.get("TZ")
    try:
        for zone in ("America/New_York", "Asia/Seoul"):
            os.environ["TZ"] = zone
            assert command("task", "show", "--id", task_id)["localDay"] == "2040-04-26"
            assert show() == after
    finally:
        if original_zone is None:
            os.environ.pop("TZ", None)
        else:
            os.environ["TZ"] = original_zone
    command("task", "update", "--id", task_id, "--day", "tomorrow")
    command("note", "update", "--id", prompt["id"], "--body", "changed private excerpt")
    command("handoff", "clear", "--task", task_id, "--ifVersion", after["version"], fails=True)
    updated = show()
    assert updated["links"][0]["changed"] and "schedule" in updated["changes"] and "private" not in str(updated)
    second = command("task", "add", "--title", "Layout")
    stamp = command("handoff", "show", "--task", second["id"])["version"]
    command("handoff", "save", "--task", second["id"], "--next", "Choose two images", "--ifVersion", stamp)
    assert command("handoff", "list", "--project", project["id"])["total"] == 1
    assert command("handoff", "list", "--project", second["id"])["total"] == 0
    assert command("handoff", "list", "--limit", "1")["nextOffset"] == 1
    assert command("handoff", "list", "--offset", "1")["items"][0]["task"] == task_id
    command("task", "complete", "--id", second["id"])
    assert command("handoff", "list", "--status", "done")["total"] == 1
    for modern in (False, True):
        for write in (False, True):
            with mcp(*(["--write"] if write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "handoff", "version": "1"},
                                             "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_handoff_list"]["annotations"]["readOnlyHint"]
                assert tools["daymark_handoff_show"]["annotations"]["readOnlyHint"]
                for name in ("save", "clear"):
                    assert ("daymark_handoff_" + name in tools) == write

                def call(name, **args):
                    data = {"name": "daymark_handoff_" + name, "arguments": args}
                    result = pipe.ask("tools/call", data, modern=modern)["result"]["structuredContent"]
                    assert "private" not in str(result)
                    return result

                assert call("list", status="open")["total"] == 1
                assert call("list", project=project["id"])["items"][0]["task"] == task_id
                row = call("show", task=task_id)
                if write:
                    changed = call("save", task=task_id, ifVersion=row["version"], next="Finish transcript")
                    assert changed["version"] != row["version"] and changed["step"] == step_id
                    assert changed["links"][0]["id"] == prompt["id"] and not changed["links"][0]["changed"]
    cleared = command("handoff", "save", "--json", "-", stdin=dict(save, ifVersion=show()["version"], step="none", notes=[]))
    assert not cleared["links"] and "step" not in cleared
    command("handoff", "clear", "--task", task_id, "--ifVersion", cleared["version"])
    assert not show()["bookmarked"]
    assert command("task", "show", "--id", task_id)["steps"] == task["steps"]
    assert command("note", "show", "--id", prompt["id"])["body"] == "changed private excerpt"
    print("Task bookmarks, change flags, link privacy, stale edits and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-handoff-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
