"""Exercise the isolated briefing across app-style CLI and MCP clients."""
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp

def check():
    task = command("task", "add", "--title", "Send proof", "--deadline", "today")
    _ = command("task", "add", "--title", "Other", "--deadline", "today")
    first = command("brief", "show", "--limit", "1")
    assert first["pending"]["total"] == 2
    assert len(first["pending"]["items"]) == 1
    assert command("brief", "show", "--offset", "1")["pending"]["items"] != first["pending"]["items"]
    assert first["tasks"] == [] and first["priorities"] == [] and not first["includesAppleCalendar"]
    payload = dict(tasks=[task["id"]], ifVersion=first["version"], intention="교정지 전달")
    command("brief", "set", "--json", "-", stdin=dict(payload, tasks=payload["tasks"] * 2), fails=True)
    command("brief", "set", "--json", "-", stdin=dict(payload, day="tomorrow"), fails=True)
    after = command("brief", "set", "--json", "-", stdin=payload)
    command("brief", "set", "--json", "-", stdin=payload, fails=True)
    assert after["version"] != first["version"]
    assert command("task", "list", "--day", "today")["total"] == 0
    assert command("brief", "show")["priorities"][0]["title"] == "Send proof"
    assert command("brief", "show", "--day", "tomorrow")["tasks"] == []
    for modern in (False, True):
        for write in (False, True):
            with mcp(*(["--write"] if write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "brief", "version": "1"},
                                             "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_brief_show"]["annotations"]["readOnlyHint"]
                assert ("daymark_brief_set" in tools) == write
                call = {"name": "daymark_brief_show", "arguments": {}}
                current = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
                assert current["tasks"] == [task["id"]]
                if write:
                    call = {"name": "daymark_brief_set", "arguments": {"ifVersion": current["version"],
                                                                      "intention": "Check " + str(modern)}}
                    changed = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
                    assert changed["tasks"] == [task["id"]] and changed["version"] != current["version"]
    print("Daily priorities, alert paging, version checks and both briefing MCP revisions passed.")

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-briefing-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
