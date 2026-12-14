"""Exercise only temporary local data, a loopback recorder and synthetic consent."""
import hashlib
import http.server
import json
import os
import pathlib
import sqlite3
import subprocess
import tempfile
import threading

from integration import BINARY, LEGACY, Model, command, mcp


def setup(folder, port):
    # Use the real desktop grant implementation. No copies of internal
    # permission hashes and no test-only command in the distributed app.
    build = BINARY.parent
    if not (build / "DaymarkCore.build").is_dir():
        build = pathlib.Path(subprocess.check_output(["swift", "build", "--show-bin-path"], text=True).strip())
        subprocess.run(["swift", "build", "--target", "DaymarkCore", "-j", "2"], check=True)
    fixture = folder / "setup"
    source = pathlib.Path(__file__).with_name("AgentMemoryFixture.swift")
    objects = sorted((build / "DaymarkCore.build").glob("*.swift.o"))
    subprocess.run(["swiftc", "-parse-as-library", "-I", build / "Modules", *objects,
                    source, "-lsqlite3", "-o", fixture], check=True)
    return json.loads(subprocess.check_output([fixture, str(port)]))


def initialize(pipe, modern):
    if not modern:
        pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                "clientInfo": {"name": "session", "version": "1"}}, modern=False)
        pipe.send("notifications/initialized", modern=False, rpc_id=None)
    return {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}


def call(pipe, modern, action, args):
    body = {"name": "daymark_agent_" + action, "arguments": args}
    return pipe.ask("tools/call", body, modern=modern)["result"]


def set_tools(enabled):
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        row = db.execute("SELECT json FROM records WHERE kind = 'memoryPolicy'").fetchone()
        settings = json.loads(row[0])
        settings["allowTools"] = enabled
        # Keep the revision here to exercise the live tool permission check
        # independently from the changed-policy check covered in Swift.
        db.execute("UPDATE records SET json=? WHERE kind='memoryPolicy'", (json.dumps(settings),))


def check_transfer(ids):
    # Keep each restricted client open while a separate process moves the
    # task. Moving a record cannot extend approval to the new project.
    for modern in (False, True):
        with mcp("--preset", "memory") as pipe:
            assert "daymark_memory_retrieve" in initialize(pipe, modern)

            def retrieve(query):
                params = {"name": "daymark_memory_retrieve", "arguments": {"query": query}}
                result = pipe.ask("tools/call", params, modern=modern)["result"]
                assert not result["isError"], result
                return result["structuredContent"]["context"]

            assert "Frosted blue" in retrieve("Cover")
            assert "Heliotrope" not in retrieve("Canaryiris")
            moved = command("task", "update", "--id", ids["proof"], "--project", ids["project"])
            assert moved["projectID"] == ids["project"]
            assert "Heliotrope" not in retrieve("Canaryiris")
            assert "Heliotrope" not in command("memory", "retrieve", "--query", "Canaryiris")["context"]
            command("task", "update", "--id", ids["proof"], "--project", ids["other"])


def check(folder, port):
    ids = setup(folder, port)
    args = {"profile": ids["profile"], "task": ids["task"], "prompt": "Review cover decisions"}
    original = command("agent", "preview", "--json", "-", stdin=args)
    assert "Frosted blue" not in original["message"]
    args["memory"] = True
    reviewed = command("agent", "preview", "--json", "-", stdin=args)
    assert reviewed["briefing"]["project"] == ids["project"]
    assert "Frosted blue" in reviewed["message"]
    assert reviewed["digest"] != original["digest"]
    command("agent", "run", "--allow-models", "--json", "-", stdin=args, fails=True)
    command("agent", "run", "--allow-models", "--json", "-", stdin=dict(args, digest=original["digest"]), fails=True)
    send = dict(args, digest=reviewed["digest"])
    command("agent", "run", "--json", "-", stdin=send, fails=True)
    assert not Model.requests
    outcome = command("agent", "run", "--allow-models", "--json", "-", stdin=send)
    assert outcome["prompt"] == args["prompt"]
    assert outcome["usage"]["inputTokens"] == 27
    assert Model.requests == [reviewed["message"]]
    receipt = command("memory", "explain", "--receipt", outcome["memoryReceiptID"])
    # Each command starts a fresh process. Validate the exact UTF-8 lines
    # after transport, workspace serialization and receipt reconstruction.
    assert not receipt["changed"] and receipt["count"] == reviewed["briefing"]["claims"] > 0
    assert reviewed["message"].endswith(receipt["context"])
    lines = receipt["context"].split("\n")[1:]
    assert [hashlib.sha256(row.encode()).hexdigest() for row in lines] == [
        choice["lineDigest"] for choice in receipt["signals"]
    ]
    stored = command("agent", "show", "--id", outcome["id"])
    assert "Frosted blue" not in str(stored) and "pendingMemory" not in stored
    for modern in (False, True):
        with mcp("--write", "--allow-models", "--tools", "daymark_agent_preview,daymark_agent_run") as pipe:
            exposed = initialize(pipe, modern)
            assert "daymark_memory_session_start" not in exposed
            assert call(pipe, modern, "preview", args)["isError"]
            assert call(pipe, modern, "run", send)["isError"]
            plain = dict(args, memory=False)
            assert call(pipe, modern, "preview", plain)["structuredContent"] == original
        with mcp() as pipe:
            exposed = initialize(pipe, modern)
            assert "daymark_agent_run" not in exposed
            assert call(pipe, modern, "preview", args)["structuredContent"] == reviewed
        with mcp("--write", "--allow-models") as pipe:
            exposed = initialize(pipe, modern)
            assert "daymark_memory_session_start" in exposed
            assert call(pipe, modern, "preview", args)["structuredContent"] == reviewed
            set_tools(False)
            assert call(pipe, modern, "preview", args)["isError"]
            assert call(pipe, modern, "run", send)["isError"]
            set_tools(True)
            assert call(pipe, modern, "run", send)["structuredContent"]["status"] == "completed"
    assert Model.requests == [reviewed["message"]] * 3
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("DELETE FROM records WHERE kind = 'agentMemoryGrant'")
    command("agent", "preview", "--json", "-", stdin=args, fails=True)
    command("agent", "run", "--allow-models", "--json", "-", stdin=send, fails=True)
    assert len(Model.requests) == 3
    check_transfer(ids)
    print("Reviewed project briefings, scoped MCP permissions and revocation passed on both versions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-session-") as root:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(root) / "session-test.sqlite")
        server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        try:
            check(pathlib.Path(root), server.server_port)
        finally:
            server.shutdown()
            server.server_close()
            thread.join(timeout=4)
