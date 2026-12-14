"""Run only Daymark and synthetic stdin. Never execute a hook command or open a provider."""
import concurrent.futures
import json
import os
import pathlib
import shlex
import sqlite3
import subprocess
import sys
import tempfile

BINARY = pathlib.Path(sys.argv[1]).resolve()
PRIVATE = "never-keep-this-fixture"


def run(*args, payload="", timeout=5):
    stdin = payload if isinstance(payload, str) else json.dumps(payload)
    result = subprocess.run([BINARY, *args], input=stdin, capture_output=True, text=True, timeout=timeout)
    assert result.returncode == 0 and result.stderr == "", (args, result.returncode, result.stderr)
    assert PRIVATE not in result.stdout
    return json.loads(result.stdout)


def check(directory):
    database = pathlib.Path(directory) / "agent-hooks.sqlite"
    os.environ["DAYMARK_DATABASE"] = str(database)
    base = ["agent", "hook", "--provider", "gemini-cli"]
    first = {"session_id": PRIVATE, "hook_event_name": "BeforeAgent",
             "timestamp": "2026-12-14T12:34:56.000Z", "prompt": PRIVATE}
    preview = run(*base, "--preview", payload=first)
    assert preview == {"provider": "gemini-cli", "status": "running", "summary": "Reviewing the request"}
    assert run(*base, payload="broken input") == {}
    assert run(*base, payload=dict(first, prompt="z" * (2 * 1024 * 1024))) == {}
    assert run(*base, "--task", "invalid", payload=first) == {}
    assert run(*base, "--provider", "claude", payload=first) == {}
    assert not database.exists()

    task = run("task", "add", "--title", "Review the sample")["id"]
    for provider in ("gemini-cli", "claude", "codex"):
        args = ["agent", "hook", "--provider", provider, "--task", task]
        hooks = run(*args, "--template")["hooks"]
        assert ("BeforeAgent" if provider == "gemini-cli" else "UserPromptSubmit") in hooks
        for entry in hooks.values():
            handler = entry[0]["hooks"][0]
            assert shlex.split(handler["command"]) == [str(BINARY), *args]
            assert handler["timeout"] == (1000 if provider == "gemini-cli" else 1)

    # Waiting for another writer must never hold up a coding session.
    lock = sqlite3.connect(str(database))
    try:
        lock.execute("BEGIN IMMEDIATE")
        assert run(*base, payload=first, timeout=2) == {}
    finally:
        lock.rollback()
        lock.close()
    assert run("agent", "list")["total"] == 0

    def start(_):
        return run(*base, "--task", task, payload=first)

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        assert list(pool.map(start, range(4))) == [{}] * 4
    rows = run("agent", "list", "--task", task)
    assert rows["total"] == 1
    for index, event in enumerate([
        dict(hook_event_name="BeforeModel", llm_request={"model": "gemini-4-neon", "messages": [PRIVATE]}),
        dict(hook_event_name="BeforeTool", tool_name="run_shell_command", tool_input={"command": PRIVATE}),
        dict(hook_event_name="Notification", notification_type="ToolPermission", message=PRIVATE),
        dict(hook_event_name="AfterAgent", prompt_response=PRIVATE),
    ], start=1):
        payload = dict(first, **event, timestamp=f"2026-12-14T12:34:56.00{index}Z")
        assert run(*base, "--task", task, payload=payload) == {}
    details = run("agent", "show", "--id", rows["items"][0]["id"])
    assert details["status"] == "completed" and details["model"] == "gemini-4-neon"
    assert not details["prompt"] and not details["output"]
    assert details["activity"][-2]["status"] == "blocked"
    assert run("agent", "list")["total"] == 1
    for file in database.parent.glob(database.name + "*"):
        assert PRIVATE.encode() not in file.read_bytes()
    print("CLI hook templates, passive output, isolated task, replay, lock and privacy checks passed.")


with tempfile.TemporaryDirectory() as scratch:
    check(scratch)
