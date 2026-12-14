"""Run with python3 -B Tests/CLI/project_plans.py /path/to/daymarkctl."""
import os
import pathlib
import tempfile

from integration import LEGACY, command, mcp


def check():
    args = {"name": "Archive", "text": "사진 선택 [15분]\n- Check paper\n- Print [60m] [after 1,2]",
            "color": "teal", "milestones": ["3=2027-03-14"]}
    preview = command("outline", "preview", "--json", "-", stdin=args)
    assert preview["linkCount"] == 2 and preview["readyCount"] == 2
    assert preview["totalMinutes"] == 105 and preview["rows"][2]["milestone"] == "2027-03-14"
    assert preview["rows"][2]["after"] == [1, 2]
    assert command("task", "list")["total"] == 0
    for problem in [{"text": "A [after 1]"}, {"milestones": ["3=2027-02-30"]}, {"linkSource": True},
                    {"milestones": ["8=2027-01-11"]}, {"milestones": ["1=2027-03-01", "1=2027-03-03"]}]:
        command("outline", "preview", "--json", "-", stdin={**args, **problem}, fails=True)
    reviewed = {**args, "digest": preview["digest"]}
    command("outline", "apply", "--json", "-", stdin=dict(reviewed, color="purple"), fails=True)
    assert command("project", "list")["total"] == 0
    saved = command("outline", "apply", "--json", "-", stdin=reviewed)
    command("outline", "apply", "--json", "-", stdin=reviewed, fails=True)
    rows = saved["tasks"]
    assert rows[2]["prerequisites"] == [rows[0]["id"], rows[1]["id"]]
    assert saved["project"]["milestones"][0]["taskID"] == rows[2]["id"]
    assert saved["project"]["tint"] == "teal" and command("task", "list", "--status", "waiting")["total"] == 1
    # A synthetic external report exercises the same answer path as a completed run.
    run = command("agent", "begin", "--title", "Print run", "--agent", "Fixture")
    source = {"run": run["id"], "name": "Print run"}
    command("outline", "preview", "--json", "-", stdin=source, fails=True)
    output = "Omit this sentence.\n- Check paper [15m]\n- 인쇄 [25분] [after 1]"
    command("agent", "report", "--id", run["id"], "--status", "completed", "--sequence", "1",
            "--summary", "Draft ready", "--output", output)
    unlinked = command("outline", "preview", "--json", "-", stdin=source)
    assert unlinked["extraction"] and unlinked["totalMinutes"] == 40 and "sourceRunID" not in unlinked
    source["linkSource"] = True
    command("outline", "apply", "--json", "-", stdin=dict(source, digest=unlinked["digest"]), fails=True)
    linked = command("outline", "preview", "--json", "-", stdin=source)
    assert linked["sourceRunID"] == run["id"]
    answer = command("outline", "apply", "--json", "-", stdin=dict(source, digest=linked["digest"]))
    assert answer["project"]["sourceRunID"] == run["id"]
    assert answer["tasks"][1]["prerequisites"] == [answer["tasks"][0]["id"]]
    assert "Omit this sentence" not in str(answer) and answer["project"]["details"] == ""
    assert command("agent", "show", "--id", run["id"])["output"] == output
    literal = dict(source, name="Edited", text="Review [30m]", literal=True)
    edited = command("outline", "preview", "--json", "-", stdin=literal)
    assert edited["rows"][0]["title"] == "Review [30m]" and edited["sourceRunID"] == run["id"]
    for modern in (False, True):
        inputs = dict(args, name="Review " + str(modern))
        for write in (False, True):
            with mcp(*(["--write"] if write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "plans", "version": "1"},
                                            "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_outline_preview"]["annotations"]["readOnlyHint"]
                assert ("daymark_outline_apply" in tools) == write
                call = {"name": "daymark_outline_preview", "arguments": inputs}
                draft = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
                assert draft["totalMinutes"] == 105
                if write:
                    call = {"name": "daymark_outline_apply", "arguments": dict(inputs, digest=draft["digest"])}
                    result = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
                    assert result["project"]["name"] == inputs["name"] and len(result["tasks"]) == 3
    print("Project outline previews, milestone dates, task links, guarded creation and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-projects-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
