"""Compare compact MCP discovery and reads with the ordinary, identically scoped server."""
import json
import os
from pathlib import Path
import select
import tempfile

from integration import LEGACY, MODERN, command, mcp
from mcp_presets import ENTRY, MUTATION, READ, handshake, inventory, names, packet


FIND, FETCH = "daymark_find", "daymark_read"
TASKS = "daymark_task_list"
PRESETS = dict(READ, memory=names("""
    memory_changes memory_contradictions memory_entity memory_evidence memory_expand memory_explain
    memory_impact memory_intervals memory_path memory_retrieve memory_search memory_session_start
    memory_similar memory_stats memory_timeline memory_triples"""))
ENTRIES = dict(ENTRY, memory="daymark_memory_stats")


def check_flags(workspace):
    for flags in (
        [], ["--preset", "all"], ["--exclude", TASKS], ["--preset", "all", "--exclude", TASKS],
        ["--preset", "planner", "--compact"], ["--tools", TASKS, "--tools", TASKS],
        ["--tools", TASKS + "," + TASKS], ["--tools", TASKS + ",daymark_task_add"],
        ["--preset", "planner", "--tools", "daymark_note_list"], ["--tools", FIND],
        ["--tools", "daymark_agent_connect"], ["--tools", "daymark_memory_session_end"],
        ["--tools", "daymark_worker_summarize"], ["--preset", "memory", "--propose"],
        ["--preset", "planner", "--write"], ["--preset", "monitor", "--allow-models"],
        ["--tools", TASKS, "--write", "--allow-models"],
    ):
        command("mcp", "--compact", *flags, "--list-tools", fails=True)
    selections = [(["--preset", preset], expected) for preset, expected in PRESETS.items()]
    selections += [
        (["--tools", TASKS + ",daymark_note_list"], {TASKS, "daymark_note_list"}),
        (["--preset", "all", "--tools", TASKS], {TASKS}),
        (["--preset", "planner", "--tools", TASKS], {TASKS}),
        (["--preset", "research", "--exclude", "daymark_note_list"], READ["research"] - {"daymark_note_list"}),
    ]
    for flags, expected in selections:
        ordinary, full = inventory(*flags)
        preview, compact = inventory(*flags, "--compact")
        assert full == compact == expected and preview["grant"] == "read"
        assert preview["compact"] is True and preview["advertised"] == [FIND, FETCH]
        assert preview["tools"] == ordinary["tools"] and all(t["access"] == "read" for t in preview["tools"])
    assert not workspace.exists(), "Previewing a selection opened a workspace"


def catalog(pipe, modern):
    # Count the actual UTF-8 JSON-RPC response, including its envelope and a fixed request ID.
    # Exclude only the line delimiter. A client may incur separate costs for later tool calls.
    pipe.send("tools/list", modern=modern)
    stream = pipe.process.stdout
    assert select.select([stream], [], [], 12)[0], "Timed out reading tools/list"
    wire = stream.readline()
    reply = json.loads(wire)
    assert reply["id"] == "req" and reply["jsonrpc"] == "2.0"
    result = reply["result"]
    assert ("resultType" in result) == modern
    if modern:
        assert result["cacheScope"] == "private" and result["ttlMs"] == 0
    assert "nextCursor" not in result
    return result["tools"], len(wire.rstrip(b"\n"))


def call(pipe, modern, name, args, deny=False):
    reply = pipe.ask("tools/call", {"name": name, "arguments": args}, modern=modern)
    if deny:
        assert reply["error"]["code"] == -32602, (name, reply)
        return
    assert "result" in reply, (name, args, reply)
    result = reply["result"]
    if result["isError"]:
        assert "structuredContent" not in result and result["content"][0]["text"]
    else:
        assert json.loads(result["content"][0]["text"]) == result["structuredContent"]
    return result


def find(pipe, modern, **fields):
    return call(pipe, modern, FIND, fields)["structuredContent"]


def discover(pipe, modern, ordinary, expected):
    originals = {row["name"]: row for row in ordinary}
    assert set(originals) == expected
    found = []
    while True:
        page = find(pipe, modern, **({"offset": len(found)} if found else {}))
        assert page["total"] == len(expected)
        assert len(page["matches"]) == min(8, len(expected) - len(found))
        for row in page["matches"]:
            name = row["name"]
            assert row["description"] == originals[name]["description"]
            assert "inputSchema" not in row, "A multi-match response should omit schemas"
            found.append(name)
        if "nextOffset" not in page:
            break
        assert page["nextOffset"] == len(found) < len(expected)
    assert found == sorted(expected)
    for name in found:
        page = find(pipe, modern, query=name)
        assert page["total"] == 1 and "nextOffset" not in page
        match, = page["matches"]
        assert match["name"] == name and match["inputSchema"] == originals[name]["inputSchema"]


def check_preset(preset, modern):
    flags = ["--preset", preset]
    with mcp(*flags) as standard, mcp(*flags, "--compact") as compact:
        handshake(standard, modern)
        handshake(compact, modern)
        ordinary, full_bytes = catalog(standard, modern)
        tools, short_bytes = catalog(compact, modern)
        assert [row["name"] for row in tools] == [FIND, FETCH]
        assert short_bytes < full_bytes, (preset, full_bytes, short_bytes)
        for tool, fields in zip(tools, ({"query", "offset"}, {"name", "arguments"})):
            assert tool["annotations"]["readOnlyHint"] and not tool["annotations"]["openWorldHint"]
            assert tool["inputSchema"]["type"] == "object"
            assert set(tool["inputSchema"]["properties"]) == fields
            assert tool["inputSchema"]["additionalProperties"] is False
            call(standard, modern, tool["name"], {}, deny=True)
        discover(compact, modern, ordinary, PRESETS[preset])
        name = ENTRIES[preset]
        # Memory is off in the fixture. A compact call must preserve its live consent check.
        direct = call(standard, modern, name, {})
        assert direct["isError"] == (preset == "memory")
        assert call(compact, modern, FETCH, {"name": name}) == direct
        call(compact, modern, name, {}, deny=True)
        if preset == "planner":
            args = {"status": "open", "limit": 1, "offset": 1}
            page = call(standard, modern, name, args)
            assert len(page["structuredContent"]["items"]) == 1
            assert call(compact, modern, FETCH, {"name": name, "arguments": args}) == page
            matches = find(compact, modern, query=" LIST   task ", offset=0)["matches"]
            assert TASKS in {row["name"] for row in matches} <= PRESETS[preset]
            assert not find(compact, modern, query="task nonexistentword")["matches"]
        print(f"{MODERN if modern else LEGACY} {preset} tools/list bytes {full_bytes} -> {short_bytes}")


def check_restrictions(modern):
    with mcp("--compact", "--tools", TASKS) as pipe:
        handshake(pipe, modern)
        page = find(pipe, modern)
        assert page["total"] == 1 and page["matches"][0]["name"] == TASKS
        assert page["matches"][0]["inputSchema"]["type"] == "object"
        assert find(pipe, modern, query="가" * 160)["total"] == 0
        end = find(pipe, modern, offset=100_000)
        assert end["total"] == 1 and end["matches"] == [] and "nextOffset" not in end
        for name, args in [
            *MUTATION.values(), ("daymark_proposal_submit", packet()), ("daymark_worker_summarize", {}),
            ("daymark_agent_run", {}), ("daymark_agent_connect", {}), ("daymark_task_show", {}),
            ("daymark_note_list", {}), ("daymark_memory_session_start", {}), ("daymark_unknown", {}),
            (FIND, {}), (FETCH, {}),
        ]:
            hidden = find(pipe, modern, query=name)
            assert not hidden["matches"] and hidden["total"] == 0, (name, hidden)
            assert call(pipe, modern, FETCH, {"name": name, "arguments": args})["isError"], name
            if name not in (FIND, FETCH):
                call(pipe, modern, name, args, deny=True)
        for fields in ({"query": 1}, {"query": None}, {"query": "가" * 161},
                       {"offset": True}, {"offset": -1}, {"offset": 100_001},
                       {"offset": 1.5}, {"offset": "0"}, {"unknown": False}):
            assert call(pipe, modern, FIND, fields)["isError"], fields
        for fields in (
            {}, {"name": ""}, {"name": 1}, {"name": TASKS, "extra": False},
            {"name": TASKS, "arguments": []}, {"name": TASKS, "arguments": None},
            {"name": TASKS, "arguments": {"status": "unknown"}},
            {"name": TASKS, "arguments": {"limit": True}}, {"name": TASKS, "arguments": {"bogus": 1}},
        ):
            assert call(pipe, modern, FETCH, fields)["isError"], fields
        call(pipe, modern, FETCH, [], deny=True)
        assert call(pipe, modern, FETCH, {"name": TASKS})["structuredContent"]["total"] == 2
    with mcp("--preset", "research", "--compact", "--exclude", "daymark_note_list") as pipe:
        handshake(pipe, modern)
        assert find(pipe, modern, query="daymark_note_list")["total"] == 0
        assert call(pipe, modern, FETCH, {"name": "daymark_note_list"})["isError"]


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-compact-") as folder:
        workspace = Path(folder) / "test.sqlite"
        os.environ["DAYMARK_DATABASE"] = str(workspace)
        check_flags(workspace)
        for title in ("표지", "Review paper"):
            command("task", "add", "--title", title)
        command("note", "add", "--title", "Paper", "--body", "Read only.")
        for revision in (False, True):
            for preset in PRESETS:
                check_preset(preset, revision)
            check_restrictions(revision)
        for group, count in (("task", 2), ("note", 1), ("agent", 0), ("proposal", 0)):
            assert command(group, "list")["total"] == count, group
    print("Compact MCP passed discovery, read parity, grant limits and malformed requests on both revisions.")
