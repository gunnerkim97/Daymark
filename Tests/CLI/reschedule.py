"""Preview, review and apply a small day repair through both public clients."""
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp


def check():
    day = "2038-03-01"
    first = command("task", "add", "--title", "사진 보정", "--day", day, "--time", "09:00",
                    "--duration", "60", "--notes", "Preserve me")
    second = command("task", "add", "--title", "B", "--day", day, "--time", "10:00", "--duration", "30")
    args = dict(day=day, resume="10:15", gap=5)

    def preview(**kw):
        return command("replan", "preview", "--json", "-", stdin=dict(args, **kw))

    one = preview(limit=1)
    two = preview(offset=one["nextOffset"])
    assert one["total"] == one["moves"] == 2 and one["minutesMoved"] == 90
    assert not one["applied"] and not one["includesAppleCalendar"]
    assert one["digest"] == two["digest"]
    assert one["items"][0]["newTime"] == "10:15"
    assert two["items"][0]["newTime"] == "11:30"
    assert preview(tasks=[])["moves"] == 0
    for invalid in [dict(tasks=["oops"]), dict(tasks=[first["id"]] * 2), dict(days=8),
                    dict(days=0), dict(resume="24:01")]:
        command("replan", "preview", "--json", "-", stdin=dict(args, **invalid), fails=True)
    no_fit = preview(resume="24:00")
    assert no_fit["deferred"] == 2 and all(row["reason"] for row in no_fit["items"])
    selection = [first["id"]]
    some = preview(tasks=selection)
    assert some["moves"] == 1 and some["items"][0]["newTime"] == "10:45"
    commit = dict(args, tasks=selection, digest=some["digest"])
    for edit in [dict(tasks=[second["id"]]), dict(gap=0), dict(digest="invalid")]:
        command("replan", "apply", "--json", "-", stdin=dict(commit, **edit), fails=True)
    command("task", "add", "--title", "Reserved", "--day", day, "--time", "11:00", "--duration", "30")
    command("replan", "apply", "--json", "-", stdin=commit, fails=True)
    assert command("task", "show", "--id", first["id"])["time"] == "09:00"
    commit["digest"] = preview(tasks=selection)["digest"]
    done = command("replan", "apply", "--json", "-", stdin=commit)
    assert done["applied"] and done["moves"] == 1
    revised = command("task", "show", "--id", first["id"])
    assert revised["notes"] == first["notes"] and revised["time"] == "11:45"
    assert command("task", "show", "--id", second["id"]) == second
    command("replan", "apply", "--json", "-", stdin=commit, fails=True)

    for modern, source in [(False, "2038-03-02"), (True, "2038-03-03")]:
        command("task", "add", "--title", "Repair", "--day", source, "--time", "09:00")
        for write in (False, True):
            with mcp(*(["--write"] if write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "replan", "version": "1"},
                                            "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_replan_preview"]["annotations"]["readOnlyHint"]
                assert ("daymark_replan_apply" in tools) == write
                query = dict(day=source, resume="12:00")
                call = {"name": "daymark_replan_preview", "arguments": query}
                current = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
                assert current["items"][0]["newTime"] == "12:00" and not current["applied"]
                if write:
                    call = {"name": "daymark_replan_apply", "arguments": dict(query, digest=current["digest"])}
                    result = pipe.ask("tools/call", call, modern=modern)["result"]
                    applied = result["structuredContent"]
                    assert applied["moves"] == 1 and applied["applied"]
                    assert pipe.ask("tools/call", call, modern=modern)["result"]["isError"]
    print("Replan selection, paging, stale protection, preserved reservations and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-replan-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
