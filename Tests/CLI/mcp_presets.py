"""The catalog a person previews is exactly the one they can call, on both protocols."""
import json
import os
import pathlib
import tempfile
import uuid

from integration import LEGACY, command, mcp


def names(raw):
    return {"daymark_" + name for name in raw.split()}


READ = {
    "planner": names("""task_list task_show project_list project_summary plan_day plan_capacity plan_fit
                        plan_options plan_forecast plan_preview replan_preview path_show"""),
    "research": names("""note_list note_show graph_context graph_recall graph_passage graph_related graph_path
                         graph_cluster research_list research_show research_citations"""),
    "monitor": names("""worker_list agent_team agent_list agent_thread connection_history connection_models
                        connection_attempts usage_report"""),
}
WRITE = {
    "planner": names("""plan_place plan_reserve plan_apply replan_apply task_add task_update task_complete
                        task_reopen task_step"""),
    "research": names("""note_add note_update research_add research_attach research_review research_highlight
                         research_answer"""),
    "monitor": names("agent_begin agent_report"),
}
PROPOSE = names("proposal_preview proposal_submit")
SUMMARIZE = names("agent_profiles worker_preview worker_summarize")
MODES = [("read", []), ("propose", ["--propose"]), ("write", ["--write"]),
         ("models", ["--write", "--allow-models"])]
ENTRY = {"planner": "daymark_task_list", "research": "daymark_note_list", "monitor": "daymark_worker_list"}
MUTATION = {
    "planner": ("daymark_task_add", {"title": "Confirm timing"}),
    "research": ("daymark_note_add", {"title": "Two references", "body": "Read locally"}),
    "monitor": ("daymark_agent_begin", {"agent": "Example", "title": "Inspect the plan"}),
}


def inventory(*opts):
    response = command("mcp", *opts, "--list-tools")
    rows = response["tools"]
    raw = [row["name"] for row in rows]
    assert raw == sorted(set(raw))
    assert all(row["description"] and row["access"] in {"read", "proposal", "write", "model"} for row in rows)
    assert "daymark_agent_connect" not in raw and "daymark_routine_enable" not in raw
    assert "DAYMARK_DATABASE" not in json.dumps(response)
    return response, set(raw)


def handshake(pipe, modern):
    if modern:
        return pipe.ask("server/discover")["result"]
    info = pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                   "clientInfo": {"name": "presets", "version": "1"}}, modern=False)["result"]
    pipe.send("notifications/initialized", rpc_id=None, modern=False)
    return info


def packet():
    return {"requestID": str(uuid.uuid4()), "title": "Discuss a handoff", "author": "Fixture",
            "reason": "Check before saving.", "changes": [{"action": "createTask", "key": "a", "title": "Only a draft"}]}


def initial_checks(file):
    all_reads, complete = inventory()
    assert all_reads == inventory("--preset", "all")[0]
    assert all_reads["grant"] == "read" and all_reads["preset"] == "all"
    assert set.union(*READ.values()) < complete
    assert "daymark_proposal_preview" in complete
    assert "daymark_proposal_submit" not in complete
    for opts in (
        ["--preset"], ["--preset", "unknown"], ["--preset", "planner", "--preset", "all"],
        ["--tools", "daymark_task_add"], ["--tools", "daymark_task_list,"], ["--tools", ""],
        ["--tools", "daymark_task_list,daymark_task_list"], ["--tools", "task_list"],
        ["--exclude", "daymark_foo"], ["--exclude", "daymark_note_list", "--tools", "daymark_task_list"],
        ["--preset", "planner", "--tools", "daymark_note_list"], ["--preset", "monitor", "--allow-models"],
        ["--preset", "monitor", "--write", "--tools", "daymark_worker_summarize"],
        ["--preset", "research", "--propose", "--allow-models"], ["--preset", "planner", "--propose", "--write"],
        ["--preset", "research", "--propose", "--tools", "daymark_note_add"],
        ["--write", "--allow-models", "--tools", "daymark_agent_connect"],
        ["--preset", "monitor", "--exclude", ",".join(READ["monitor"])]
    ):
        command("mcp", "--list-tools", *opts, fails=True)
    assert not file.exists(), "Inventory or invalid flags opened a workspace"


def check_grant(preset, mode, flags, modern):
    opts = ["--preset", preset, *flags]
    info, expected = inventory(*opts)
    assert info["preset"] == preset and info["grant"] == mode
    names_for_mode = set(READ[preset])
    if mode != "read":
        names_for_mode.update(PROPOSE)
    if mode in ("write", "models"):
        names_for_mode.update(WRITE[preset])
    if mode == "models" and preset == "monitor":
        names_for_mode.update(SUMMARIZE)
    assert expected == names_for_mode, (opts, expected ^ names_for_mode)
    with mcp(*opts) as pipe:
        intro = handshake(pipe, modern)["instructions"]
        assert "daymark_workspace_today" not in intro
        actual = pipe.ask("tools/list", modern=modern)["result"]["tools"]
        assert [v["name"] for v in actual] == sorted(expected)
        assert [v["description"] for v in actual] == [v["description"] for v in info["tools"]]
        for meta, entry in zip(info["tools"], actual):
            assert entry["annotations"]["readOnlyHint"] == (meta["access"] == "read")
            assert entry["annotations"]["openWorldHint"] == (meta["access"] == "model")
        def call(name, args=None):
            return pipe.ask("tools/call", {"name": name, "arguments": args or {}}, modern=modern)
        assert not call(ENTRY[preset])["result"]["isError"]
        for name in ({"daymark_agent_run", "daymark_agent_connect", "daymark_worker_summarize",
                      "daymark_routine_run", "daymark_workspace_search", "daymark_agent_show",
                      *ENTRY.values(), *[v[0] for v in MUTATION.values()]} - expected):
            assert call(name)["error"]["code"] == -32602, (name, opts)
        draft = packet()
        if mode == "read":
            assert call("daymark_proposal_submit", draft)["error"]["code"] == -32602
        else:
            assert not call("daymark_proposal_preview", draft)["result"]["structuredContent"]["saved"]
            receipt = call("daymark_proposal_submit", draft)["result"]["structuredContent"]
            assert receipt["state"] == "pending" and receipt["appliedCount"] == 0
        name, args = MUTATION[preset]
        if mode in ("read", "propose"):
            assert call(name, args)["error"]["code"] == -32602
        else:
            assert not call(name, args)["result"]["isError"]
        if "daymark_worker_summarize" in expected:
            # An empty payload is rejected before any model call.
            assert call("daymark_worker_summarize")["result"]["isError"]


def check_custom(modern):
    for opts, expected, denied in [
        (["--preset", "planner", "--write", "--tools", "daymark_task_list,daymark_plan_capacity"],
         names("task_list plan_capacity"), ["daymark_task_add", "daymark_plan_day", "daymark_proposal_submit"]),
        (["--preset", "research", "--exclude", "daymark_note_show,daymark_graph_path"],
         READ["research"] - names("note_show graph_path"), ["daymark_note_show", "daymark_graph_path"]),
        (["--tools", "daymark_agent_list"], names("agent_list"), ["daymark_agent_show", "daymark_task_list"]),
        (["--preset", "monitor", "--propose", "--exclude", "daymark_proposal_submit"],
         READ["monitor"] | names("proposal_preview"), ["daymark_proposal_submit", "daymark_agent_report"]),
        (["--write", "--allow-models", "--tools", "daymark_worker_list"],
         names("worker_list"), ["daymark_worker_summarize", "daymark_agent_run", "daymark_agent_begin"])
    ]:
        assert inventory(*opts)[1] == expected
        with mcp(*opts) as pipe:
            handshake(pipe, modern)
            actual = pipe.ask("tools/list", modern=modern)["result"]["tools"]
            assert [v["name"] for v in actual] == sorted(expected)
            for name in denied:
                reply = pipe.ask("tools/call", {"name": name, "arguments": {"title": "Rejected"}}, modern=modern)
                assert reply["error"]["code"] == -32602
            assert [v["name"] for v in pipe.ask("tools/list", modern=modern)["result"]["tools"]] == sorted(expected)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-presets-") as scratch:
        path = pathlib.Path(scratch) / "workspace.sqlite"
        os.environ["DAYMARK_DATABASE"] = str(path)
        initial_checks(path)
        for revision in (False, True):
            for area in READ:
                for grant, flags in MODES:
                    check_grant(area, grant, flags, revision)
            check_custom(revision)
        assert command("task", "list")["total"] == 4, "Draft submission or an excluded write changed tasks"
        assert command("note", "list")["total"] == 4
        assert command("agent", "list")["total"] == 4
        assert command("proposal", "list")["total"] == 18
    print("Planner, Research and Monitor catalogs, grant isolation, exact tool lists and excluded calls passed both MCP revisions.")
