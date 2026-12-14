"""End-to-end checks using an isolated database and a loopback fixture. No API keys."""
import contextlib
import http.server
import json
import os
import pathlib
import select
import subprocess
import sys
import tempfile
import threading
import time
import uuid

BINARY = pathlib.Path(sys.argv[1]).resolve()
MODERN = "2026-07-28"
LEGACY = "2025-11-25"
VERSION = "io.modelcontextprotocol/protocolVersion"
CAPS = "io.modelcontextprotocol/clientCapabilities"
META = {VERSION: MODERN, CAPS: {}}


def command(*args, stdin=None, fails=False):
    data = None if stdin is None else json.dumps(stdin)
    proc = subprocess.run([BINARY, *args], input=data, text=True, capture_output=True, timeout=15)
    if fails:
        assert proc.returncode != 0 and not proc.stdout, (args, proc.stdout)
        return json.loads(proc.stderr)["error"]
    assert proc.returncode == 0, (args, proc.stderr)
    return json.loads(proc.stdout)


def batch_checks():
    args = {"text": "- [ ] 사진 보정 tomorrow #proof 30m\n  - [ ] Choose 3 shots\n- [x] Done\n- [ ] New draft\nNew draft"}
    preview = command("batch", "preview", "--json", "-", stdin=args)
    assert preview["selected"] == 2 and preview["total"] == 4 and preview["ready"]
    assert preview["items"][0]["steps"][0]["title"] == "Choose 3 shots"
    revised = dict(args, digest=preview["digest"], lines=["3"])
    command("batch", "apply", "--json", "-", stdin=revised, fails=True)
    command("batch", "preview", "--json", "-", stdin=dict(args, lines=["2"]), fails=True)
    args["digest"] = preview["digest"]
    saved = command("batch", "apply", "--json", "-", stdin=args)
    assert [row["line"] for row in saved["items"]] == [1, 4]
    assert command("task", "show", "--id", saved["items"][0]["id"])["tags"] == ["proof"]
    command("batch", "apply", "--json", "-", stdin=args, fails=True)
    print("Batch capture, Markdown steps, reviewed selection, duplicate detection and replay protection passed.")


def task_view_checks():
    starters = command("view", "list")
    assert starters["total"] == 4 and all(x["starter"] for x in starters["items"])
    args = ["--tags", "proof", "--maxMinutes", "45", "--planned", "tomorrow"]
    matches = command("view", "preview", *args)
    assert matches["total"] == 1 and matches["remainingMinutes"] == 30
    view = command("view", "add", "--name", "Print", *args)
    assert view["count"] == 1 and view["pinned"]
    command("view", "add", "--name", "Print", *args, fails=True)
    command("view", "update", "--id", starters["items"][0]["id"], "--name", "New name", fails=True)
    linked = command("view", "tasks", "--id", view["id"])
    assert linked == matches
    revised = command("view", "update", "--id", view["id"], "--maxMinutes", "10", "--ifVersion", view["version"])
    assert not revised["count"]
    command("view", "update", "--id", view["id"], "--maxMinutes", "45", "--ifVersion", view["version"], fails=True)
    command("task", "add", "--title", "Color proof", "--day", "tomorrow", "--tags", "proof", "--duration", "10")
    assert command("view", "tasks", "--id", view["id"])["total"] == 1
    result = command("workspace", "search", "--query", "color #pr", "--kind", "task")
    assert result["count"] == 1 and result["items"][0]["tag"] == "proof"
    assert command("workspace", "search", "--query", "Print", "--kind", "view")["items"][0]["id"] == view["id"]
    assert command("workspace", "search", "--query", "approval", "--kind", "milestone")["count"] == 1
    print("Live task view counts, filters, starter protection and concurrent edits passed.")


def meeting_checks():
    title = "Weekly type check"
    present = command("task", "add", "--title", title)
    note = command("meeting", "add", "--title", "Proofing meeting", "--actions", title,
                   "--decisions", "Use the second weight", "--tags", "fonts")
    assert note["meeting"]["actions"][0]["title"] == title
    identity = ["--id", note["id"]]
    command("note", "update", *identity, "--body", "Flatten by accident", fails=True)
    note = command("meeting", "action", *identity, "--title", "수정본 발송", "--owner", "Mina", "--deadline", "tomorrow")
    ids = [row["id"] for row in note["meeting"]["actions"]]
    plan = command("meeting", "preview", *identity)
    assert plan["actions"][0]["existing"]["id"] == present["id"] and plan["actions"][1]["suggested"]
    old = ["meeting", "apply", *identity, "--attach", ids[0], "--create", ids[1], "--digest", plan["digest"]]
    command("task", "update", "--id", present["id"], "--notes", "Changed during review")
    command(*old, fails=True)
    plan = command("meeting", "preview", *identity)
    old[-1] = plan["digest"]
    saved = command(*old)
    assert saved["attached"] == 1 and len(saved["created"]) == 1
    command(*old, fails=True)
    task_id = saved["created"][0]["id"]
    assert saved["note"]["meeting"]["actions"][1]["taskID"] == task_id
    result = command("note", "list", "--task", task_id)["items"][0]
    assert result["linkedActions"] == 2 and "meeting" not in result
    assert command("graph", "context", "--task", task_id)["items"][0]["id"] == note["id"]
    print("Meeting proposals, explicit matches, stale protection, compact note lists and graph links passed.")


def dependency_checks():
    a = command("task", "add", "--title", "Review the proof")
    b = command("task", "add", "--json", "-", stdin={"title": "Send the proof", "prerequisites": [a["id"]]})
    assert b["blocked"] and b["waitingOn"] == [a["id"]]
    assert command("view", "preview", "--state", "waiting")["total"] == 1
    assert command("task", "list", "--status", "waiting")["items"][0]["id"] == b["id"]
    assert command("task", "show", "--id", a["id"])["unlocks"] == [b["id"]]
    for invalid in [[b["id"]], [a["id"]], ["not a UUID"]]:
        command("task", "update", "--json", "-", stdin={"id": a["id"], "prerequisites": invalid}, fails=True)
    command("task", "complete", "--id", a["id"])
    assert not command("task", "show", "--id", b["id"])["blocked"]
    assert command("view", "preview", "--state", "waiting")["total"] == 0
    assert b["id"] in [x["id"] for x in command("task", "list", "--status", "ready")["items"]]
    command("task", "reopen", "--id", a["id"])
    assert command("task", "show", "--id", b["id"])["blocked"]
    changed = command("task", "update", "--json", "-", stdin={"id": b["id"], "prerequisites": []})
    assert not changed["waitingOn"] and not changed.get("prerequisites")
    print("Task prerequisites, downstream links, cycle rejection and readiness checks passed.")


def fit_checks():
    project = command("project", "add", "--name", "Open time")
    task = command("task", "add", "--title", "Check envelope", "--project", project["id"], "--duration", "15")
    args = ["--day", "tomorrow", "--project", project["id"], "--maxMinutes", "20"]
    preview = command("plan", "fit", *args)
    assert preview["total"] == 1 and not preview["includesAppleCalendar"]
    match = preview["suggestions"][0]
    assert match["task"]["id"] == task["id"] and match["endsAt"] - match["startsAt"] == 15
    command("plan", "reserve", *args, "--id", task["id"], "--digest", "not-valid", fails=True)
    command("task", "update", "--id", task["id"], "--priority", "2")
    command("plan", "reserve", *args, "--id", task["id"], "--digest", match["digest"], fails=True)
    fresh = command("plan", "fit", *args)["suggestions"][0]
    book = ["plan", "reserve", *args, "--id", task["id"], "--digest", fresh["digest"]]
    reserved = command(*book)
    assert reserved["reserved"] and reserved["task"]["minute"] == fresh["startsAt"]
    command(*book, fails=True)
    assert command("plan", "fit", *args)["total"] == 0
    print("Task suggestions, project filters, stale choices, confirmed reservation and replay checks passed.")


def split_checks():
    item = command("task", "add", "--json", "-", stdin={
        "title": "Publish", "duration": 97, "steps": ["Edit", "Print", "Send"]
    })
    args = ["--id", item["id"], "--steps", "true", "--schedule", "true", "--day", "tomorrow"]
    original = command("split", "preview", *args)
    assert original["ready"] and sum(x["duration"] for x in original["parts"]) == 97
    command("task", "update", "--id", item["id"], "--priority", "2")
    command("split", "apply", *args, "--digest", original["digest"], fails=True)
    fresh = command("split", "preview", *args)
    assert fresh["parts"][-1]["id"] == item["id"]
    assert [x["title"] for x in fresh["parts"]] == ["Edit", "Print", "Send"]
    applied = command("split", "apply", *args, "--digest", fresh["digest"])
    assert applied["applied"] and applied["parts"] == fresh["parts"]
    command("split", "apply", *args, "--digest", fresh["digest"], fails=True)
    last = command("task", "show", "--id", item["id"])
    assert last["waitingOn"] == [fresh["parts"][1]["id"]] and last["part"]["number"] == 3
    print("Split sessions, preserved identity, stale preview, step titles and replay checks passed.")


def task_checks():
    assert command("workspace", "today")["plannedCount"] == 0
    for name, value in [("duration", 0), ("duration", True), ("day", "2027-02-29"),
                        ("time", "24:00"), ("time", "10:60"), ("priority", 4),
                        ("tags", "a,b"), ("extra", None)]:
        command("task", "add", "--json", "-", stdin={"title": "invalid", name: value}, fails=True)
    assert command("task", "list")["total"] == 0
    project = command("project", "add", "--name", "Studio", "--tint", "teal")
    changed = command("project", "update", "--id", project["id"], "--name", "Studio 2")
    assert changed["name"] == "Studio 2"
    assert command("project", "list")["items"] == [changed]
    item = command("task", "add", "--json", "-", stdin={
        "title": "내일 디자인 검토", "project": project["id"], "day": "tomorrow", "time": "9:45",
        "tags": ["design", "winter"], "steps": ["Ask Kim", "Choose, document"], "repeat": "weekly"
    })
    uid = item["id"]
    assert item["time"] == "09:45" and item["minute"] == 585
    assert command("task", "list", "--tag", "winter", "--project", project["id"])["total"] == 1
    m = ["project", "milestone", "--id", project["id"]]
    with_date = command(*m, "--title", "Approval", "--day", "today", "--task", uid,
                        "--ifVersion", changed["version"])
    point = with_date["milestones"][0]["id"]
    summary = command("project", "summary", "--id", project["id"])
    assert summary["scheduled"] == 1 and summary["keyDates"]["total"] == 1
    assert summary["attention"]["items"][0]["issue"] == "taskAfterMilestone"
    command(*m, "--milestone", point, "--done", "true", "--ifVersion", changed["version"], fails=True)
    command(*m, "--task", uid, fails=True)
    command(*m, "--title", "Wrong project", "--day", "today", "--task", str(uuid.uuid4()), fails=True)
    saved = command(*m, "--milestone", point, "--done", "true", "--ifVersion", with_date["version"])
    assert saved["milestones"][0]["completedAt"]
    assert command("project", "summary", "--id", project["id"])["attention"]["total"] == 0
    step = command("task", "step", "--id", uid, "--step", item["steps"][1]["id"],
                   "--done", "true", "--ifVersion", item["version"])
    assert step["steps"][1]["isDone"]
    assert "changed" in command("task", "update", "--id", uid, "--ifVersion", item["version"],
                                "--title", "lost update", fails=True)
    updated = command("task", "update", "--id", uid, "--notes", "Print sheets", "--ifVersion", step["version"])
    assert updated["notes"] == "Print sheets" and updated["title"] == item["title"]
    successor = command("task", "complete", "--id", uid)["nextID"]
    command("task", "reopen", "--id", uid)
    assert command("task", "complete", "--id", uid)["nextID"] == successor
    assert command("task", "list", "--status", "all")["total"] == 2
    assert command("task", "list", "--status", "all", "--limit", "1")["nextOffset"] == 1
    command("focus", "start", "--task", uid, "--minutes", "5")
    command("focus", "start", fails=True)
    assert command("focus", "pause")["paused"]
    assert not command("focus", "resume")["paused"]
    assert not command("focus", "finish")["active"]
    assert command("focus", "history", "--task", uid)["total"] == 1
    first = command("focus", "history", "--task", uid)["items"][0]
    cue = ["focus", "mark", "--id", first["id"], "--ifVersion", first["version"]]
    assert command(*cue, "--text", "Review page two")["cue"] == "Review page two"
    command(*cue, "--text", "Stale edit", fails=True)
    assert command("focus", "break", "--minutes", "5")["isBreak"]
    command("focus", "start", fails=True)
    assert command("focus", "pause")["paused"]
    assert command("focus", "resume")["isBreak"]
    assert not command("focus", "finish")["active"]
    assert command("focus", "history")["total"] == 1
    assert command("review", "days", "--days", "1")["items"][0]["completed"] == 1
    print("Tasks, recurrence, project, version checks, focus and daily review passed.")
    return uid


def plan_checks():
    loose = command("task", "add", "--title", "Loose task", "--duration", "45")
    args = ["--day", "tomorrow", "--start", "09:00", "--end", "11:00"]
    availability = command("plan", "capacity", *args)
    assert not availability["usesSavedHours"] and not availability["includesAppleCalendar"]
    assert availability["days"][0]["openMinutes"] == 90
    assert availability["days"][0]["slots"] == [{"start": 540, "end": 585}, {"start": 615, "end": 660}]
    first = command("plan", "preview", *args)
    assert first["capacityBefore"] == availability["days"]
    assert not first["applied"] and first["changes"][0]["time"] == "09:00"
    assert command("task", "show", "--id", loose["id"]).get("day") is None
    command("task", "add", "--title", "Meeting", "--day", "tomorrow", "--time", "09:00")
    command("plan", "apply", *args, "--digest", first["digest"], fails=True)
    second = command("plan", "preview", *args)
    assert second["changes"][0]["time"] == "10:15"
    assert command("plan", "apply", *args, "--digest", second["digest"])["applied"]
    day = command("plan", "day", "--day", "tomorrow")
    assert day["bookedMinutes"] == 105 and day["conflictMinutes"] == 0
    print("Schedule preview, stale digest, apply and agenda checks passed.")


def note_checks(uid):
    a = command("note", "add", "--title", "Paper", "--task", uid, "--body", "Cyclus stock")
    b = command("note", "add", "--json", "-", stdin={"title": "Invoice", "links": [a["id"]],
                                                       "body": "A multiline note.\n" + ("한글" * 12000)})
    assert command("note", "list", "--query", "Cyclus")["items"][0]["id"] == a["id"]
    assert command("graph", "related", "--id", a["id"])["items"][0]["kind"] == "backlink"
    context = command("graph", "context", "--task", uid, "--characters", "600")["items"]
    assert [entry["id"] for entry in context] == [a["id"], b["id"]]
    assert sum(len(entry["excerpt"]) for entry in context) <= 600
    command("note", "update", "--id", b["id"], "--title", "New", "--ifVersion", b["version"])
    command("note", "update", "--id", b["id"], "--title", "Old", "--ifVersion", b["version"], fails=True)
    command("note", "add", "--title", "Invalid", "--links", str(uuid.uuid4()), fails=True)
    command("note", "add", "--title", "Invalid", "--source", "file:///tmp", fails=True)
    command("graph", "context", fails=True)
    c = command("note", "add", "--title", "Typography", "--tags", "print", "--links", b["id"])
    d = command("note", "add", "--title", "Binding", "--tags", "print")
    walk = command("graph", "path", "--from", a["id"], "--to", c["id"])
    assert [node["id"] for node in walk["notes"]] == [a["id"], b["id"], c["id"]]
    assert walk["hops"] == 2 and all(not edge["isSuggestion"] for edge in walk["edges"])
    assert command("graph", "path", "--from", c["id"], "--to", d["id"])["status"] == "disconnected"
    path = command("graph", "path", "--from", a["id"], "--to", d["id"], "--suggestions", "true")
    assert path["suggestionCount"] == 1 and path["edges"][-1]["isSuggestion"]
    cluster = command("graph", "cluster", "--id", a["id"], "--limit", "2")
    assert len(cluster["notes"]) == 2 and cluster["hasMore"]
    command("graph", "cluster", "--id", a["id"], "--limit", "129", fails=True)
    print("Library search, link paths, provenance, suggestions and version checks passed.")
    return a["id"]


def research_checks(task, note):
    question = command("research", "add", "--task", task, "--title", "Which paper?", "--sources", note)
    uid = question["id"]
    assert question["sourceCount"] == 1 and question["sources"][0]["citation"] == 1
    command("research", "add", "--title", "Should roll back", "--sources", str(uuid.uuid4()), fails=True)
    assert command("research", "list")["total"] == 1
    article = command("note", "add", "--title", "Transcript", "--body", "판화 잉크. 잉크.")
    attached = command("research", "attach", "--id", uid, "--sources", article["id"], "--ifVersion", question["version"])
    assert attached["sources"][1]["title"] == "Transcript"
    command("research", "review", "--id", uid, "--source", note, "--ifVersion", question["version"], fails=True)
    for source in (article["id"], note):
        attached = command("research", "review", "--id", uid, "--source", source, "--ifVersion", attached["version"])
    assert command("research", "show", "--id", uid)["version"] == attached["version"]
    assert attached["reviewedIDs"] == sorted([note, article["id"]])
    for quote in ("잉크", "not found"):
        command("research", "highlight", "--id", uid, "--source", article["id"], "--quote", quote, fails=True)
    saved = command("research", "highlight", "--id", uid, "--source", article["id"],
                    "--quote", "판화 잉크", "--comment", "Confirm ink", "--ifVersion", attached["version"])
    assert saved["highlightCount"] == 1
    result = command("research", "answer", "--id", uid, "--answer", "Try a sample [2].", "--ifVersion", saved["version"])
    answer = command("note", "show", "--id", result["synthesisID"])
    assert answer["links"] == [note, article["id"]] and "판화 잉크 [2]" in answer["body"]
    assert "[1] Paper" in answer["body"] and "[2] Transcript" in answer["body"]
    assert command("research", "list", "--task", task, "--query", "paper")["total"] == 1
    print("Research questions, exact quotes, independent revisions and citations passed.")


def agent_checks(uid):
    run = command("agent", "begin", "--title", "Verify specs", "--agent", "Reviewer", "--task", uid)
    args = ["agent", "report", "--id", run["id"]]
    command(*args, "--status", "running", "--sequence", "1", "--summary", "Reading", "--inputTokens", "100")
    stale = command(*args, "--status", "blocked", "--sequence", "1", "--summary", "Stale")
    assert stale["summary"] == "Reading"
    command(*args, "--status", "running", "--sequence", "2", "--summary", "Bad reading",
            "--cachedInputTokens", "101", fails=True)
    done = command(*args, "--status", "completed", "--sequence", "3", "--summary", "Verified",
                   "--output", "OK", "--outputTokens", "20", "--estimatedCostUSD", "0.003")
    assert "output" not in done and done["usage"]["inputTokens"] == 100
    detail = command("agent", "show", "--id", run["id"])
    assert detail["output"] == "OK" and "activity" not in done
    assert [step["summary"] for step in detail["activity"]] == ["Started work", "Reading", "Verified"]
    assert command("agent", "team")["total"] == 0
    assert command("agent", "list", "--batch", str(uuid.uuid4()))["total"] == 0
    report = command("usage", "report", "--task", uid)["totals"]
    assert (report["inputTokens"], report["outputTokens"], report["priced"]) == (100, 20, 1)
    assert report["estimatedCostUSD"] == 0.003
    command("agent", "run", "--profile", str(uuid.uuid4()), "--prompt", "Refuse unapproved", fails=True)
    print("External agent progress, metering and ordering checks passed.")


def routine_checks():
    args = ["routine", "add", "--title", "Morning", "--action", "dayPlan"]
    command(*args, "--daily", "09:00", "--interval", "30", fails=True)
    job = command(*args, "--cron", "0 9 * * MON-FRI", "--zone", "Asia/Seoul")
    assert not command("routine", "disable", "--id", job["id"])["enabled"]
    run = command("routine", "run", "--id", job["id"])
    assert run["status"] == "succeeded"
    assert command("note", "show", "--id", run["noteID"])["body"]
    assert command("routine", "history", "--id", job["id"])["items"][0]["id"] == run["id"]
    assert command("routine", "enable", "--id", job["id"])["enabled"]
    print("Cron, workflow status and note creation passed.")


class Pipe:
    def __init__(self, process):
        self.process = process

    def write(self, value):
        raw = value if isinstance(value, bytes) else json.dumps(value).encode()
        self.process.stdin.write(raw + b"\n")
        self.process.stdin.flush()

    def read(self):
        assert select.select([self.process.stdout], [], [], 12)[0], "Timed out waiting for MCP"
        result = self.process.stdout.readline()
        assert result, "Unexpected MCP EOF"
        return json.loads(result)

    def send(self, method, params=None, rpc_id="req", modern=True):
        values = dict(params or {})
        if modern:
            values.setdefault("_meta", META)
        request = {"jsonrpc": "2.0", "method": method, "params": values}
        if rpc_id is not None:
            request["id"] = rpc_id
        self.write(request)

    def ask(self, method, params=None, rpc_id="req", modern=True):
        self.send(method, params, rpc_id, modern)
        reply = self.read()
        assert reply["jsonrpc"] == "2.0" and reply["id"] == rpc_id, reply
        if "result" in reply:
            assert ("resultType" in reply["result"]) == modern
        return reply


@contextlib.contextmanager
def mcp(*args):
    process = subprocess.Popen([BINARY, "mcp", *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, bufsize=0)
    try:
        yield Pipe(process)
        process.stdin.close()
        assert process.wait(timeout=10) == 0, process.stderr.read()
        assert not process.stdout.read(), "Unexpected extra message on MCP stdout"
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()


def mcp_checks():
    command("mcp", "--allow-models", fails=True)
    with mcp() as pipe:
        pipe.write(b"{")
        assert pipe.read()["error"]["code"] == -32700
        pipe.write(b"x" * (2 * 1024 * 1024 + 1))
        assert pipe.read()["error"]["code"] == -32700
        pipe.write({"jsonrpc": "2.0", "id": True, "method": "ping"})
        assert pipe.read()["error"]["code"] == -32600
        assert pipe.ask("tools/list", modern=False)["error"]["code"] == -32602
        init = pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "tests", "version": "1"},
                                      "capabilities": {}}, 1, modern=False)
        assert init["result"]["protocolVersion"] == LEGACY
        pipe.send("notifications/initialized", rpc_id=None, modern=False)
        tools = pipe.ask("tools/list", rpc_id=2, modern=False)["result"]["tools"]
        assert {"daymark_project_summary", "daymark_graph_path", "daymark_graph_cluster", "daymark_research_show"} <= {tool["name"] for tool in tools}
        assert "daymark_research_highlight" not in {tool["name"] for tool in tools}
        assert all(tool["annotations"]["readOnlyHint"] for tool in tools)
        assert all(tool["inputSchema"]["additionalProperties"] is False for tool in tools)
        call = {"name": "daymark_task_add", "arguments": {"title": "No access"}}
        assert pipe.ask("tools/call", call, modern=False)["error"]["code"] == -32602
        result = pipe.ask("tools/call", {"name": "daymark_task_list"}, modern=False)["result"]
        assert result["structuredContent"] == json.loads(result["content"][0]["text"])
    with mcp("--write") as pipe:
        invalid = {"_meta": {VERSION: "2099-09-09", CAPS: {}}}
        error = pipe.ask("server/discover", invalid)["error"]
        assert error["code"] == -32022 and MODERN in error["data"]["supported"]
        assert pipe.ask("server/discover", {"_meta": {VERSION: MODERN}})["error"]["code"] == -32602
        discover = pipe.ask("server/discover")["result"]
        assert discover["cacheScope"] == "private" and MODERN in discover["supportedVersions"]
        names = [row["name"] for row in pipe.ask("tools/list")["result"]["tools"]]
        assert names == sorted(set(names))
        assert "daymark_research_highlight" in names
        assert "daymark_task_add" in names and "daymark_agent_run" not in names
        assert "daymark_routine_run" not in names and "daymark_agent_connect" not in names
        call = {"name": "daymark_task_add", "arguments": {"title": "MCP test", "duration": False}}
        assert pipe.ask("tools/call", call)["result"]["isError"]
        call["arguments"]["duration"] = 25
        saved = pipe.ask("tools/call", call)["result"]["structuredContent"]
        assert command("task", "show", "--id", saved["id"])["duration"] == 25
        assert pipe.ask("tools/list", modern=False)["error"]["code"] == -32602
        assert pipe.ask("does/not/exist")["error"]["code"] == -32601
    print("Legacy and modern MCP framing, negotiation, tools and permission checks passed.")


class Model(http.server.BaseHTTPRequestHandler):
    started = threading.Event()
    release_response = threading.Event()
    requests = []

    def log_message(self, *args):
        pass

    def do_POST(self):
        assert self.path == "/v1/chat/completions" and not self.headers.get("Authorization")
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        message = body["messages"][0]["content"]
        self.requests.append(message)
        if "WAIT FOR CANCEL" in message:
            self.started.set()
            self.release_response.wait(8)
        payload = {"model": "fixture", "choices": [{"message": {"content": "Processed.\nLocal fixture"}}],
                   "usage": {"prompt_tokens": 27, "completion_tokens": 6}}
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        with contextlib.suppress(BrokenPipeError, ConnectionResetError):
            self.wfile.write(json.dumps(payload).encode())


def local_model_checks(uid, note):
    fixture = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model)
    worker = threading.Thread(target=fixture.serve_forever, daemon=True)
    worker.start()
    try:
        endpoint = "http://127.0.0.1:%s/v1" % fixture.server_port
        profile = command("agent", "connect", "--provider", "llama.cpp", "--endpoint", endpoint, "--model", "fixture")
        args = {"profile": profile["id"], "prompt": "Summarize", "task": uid, "noteIDs": [note]}
        command("agent", "run", "--json", "-", stdin=args, fails=True)
        assert not Model.requests
        preview = command("agent", "preview", "--json", "-", stdin=args)
        assert "Print sheets" in preview["message"] and preview["model"] == "fixture"
        result = command("agent", "run", "--allow-models", "--json", "-", stdin=dict(args, digest=preview["digest"]))
        assert result["summary"] == "Processed." and result["usage"]["inputTokens"] == 27
        assert "Cyclus stock" in Model.requests[0] and "Print sheets" in Model.requests[0]
        assert "A multiline note" not in Model.requests[0]
        follow = command("agent", "preview", "--parent", result["id"], "--prompt", "How?")
        assert "Local fixture" in follow["message"] and "Summarize" in follow["message"]
        args["parent"] = result["id"]
        with mcp("--write", "--allow-models") as pipe:
            call = {"name": "daymark_agent_run", "arguments": args}
            response = pipe.ask("tools/call", call)["result"]["structuredContent"]
            assert response["status"] == "completed" and response["parentRunID"] == result["id"]
            assert "Local fixture" in Model.requests[-1]
            args["prompt"] = "WAIT FOR CANCEL"
            pipe.send("tools/call", call, rpc_id="long")
            assert Model.started.wait(6)
            pipe.send("notifications/cancelled", {"requestId": "long"}, rpc_id=None)
            assert pipe.ask("ping", rpc_id="ack")["result"]["resultType"] == "complete"
            Model.release_response.set()
            for _ in range(50):
                cancelled = command("agent", "list", "--model", "fixture", "--status", "cancelled")
                if cancelled["total"]:
                    break
                time.sleep(0.05)
            assert cancelled["total"] == 1
    finally:
        Model.release_response.set()
        fixture.shutdown()
        fixture.server_close()
    print("Local model permission, context, usage, live cancellation and concurrent MCP ping passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-cli-") as directory:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(directory) / "workspace.sqlite")
        remaining = {name for name, fn in globals().items() if name.endswith("_checks") and callable(fn)}

        def run(suite, *params):
            remaining.remove(suite.__name__)
            return suite(*params)

        task_id = run(task_checks)
        run(plan_checks)
        note_id = run(note_checks, task_id)
        run(research_checks, task_id, note_id)
        run(agent_checks, task_id)
        run(routine_checks)
        run(mcp_checks)
        run(local_model_checks, task_id, note_id)
        run(batch_checks)
        run(task_view_checks)
        run(meeting_checks)
        run(dependency_checks)
        run(fit_checks)
        run(split_checks)
        assert not remaining, f"Unregistered CLI checks: {sorted(remaining)}"
    print("All CLI integration checks passed.")
