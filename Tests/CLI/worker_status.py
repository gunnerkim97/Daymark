"""Synthetic worker summaries, metering, privacy and both MCP revisions."""
import http.server
import os
import pathlib
import tempfile
import threading
from integration import LEGACY, Model, command, mcp

def check():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        endpoint = f"http://127.0.0.1:{server.server_port}/v1"
        profile = command("agent", "connect", "--provider", "omlx", "--endpoint", endpoint, "--model", "fixture")
        task = command("task", "add", "--title", "Confidential task title")
        run = command("agent", "begin", "--title", "Worker 1", "--agent", "Reviewer", "--task", task["id"])
        uid = run["id"]
        sibling = command("agent", "begin", "--title", "Sibling", "--agent", "Writer", "--task", task["id"])
        command("agent", "report", "--id", sibling["id"], "--sequence", "1", "--status", "running",
                "--summary", "Other agent's private work")
        options = {"id": uid, "profile": profile["id"], "goal": "decision"}
        first = command("worker", "preview", "--json", "-", stdin=options)
        command("agent", "report", "--id", uid, "--status", "blocked", "--sequence", "1",
                "--summary", "Waiting for approval")
        command("worker", "summarize", "--allow-models", "--json", "-", stdin=dict(options, digest=first["digest"]), fails=True)
        second = command("worker", "preview", "--json", "-", stdin=options)
        reviewed = dict(options, digest=second["digest"])
        assert first["digest"] != second["digest"] and "Waiting for approval" in second["message"]
        assert task["title"] not in second["message"] and "private work" not in second["message"]
        command("worker", "summarize", "--json", "-", stdin=reviewed, fails=True)
        assert Model.requests == []
        output = command("worker", "summarize", "--allow-models", "--json", "-", stdin=reviewed)
        assert output["source"] == uid and output["run"]["status"] == "completed"
        assert Model.requests == [second["message"]]
        command("worker", "summarize", "--allow-models", "--json", "-", stdin=reviewed, fails=True)
        assert len(Model.requests) == 1
        command("worker", "preview", "--json", "-", stdin=dict(options, id=output["run"]["id"]), fails=True)
        reports = command("worker", "list", "--task", task["id"])["items"]
        assert len(reports) == 2
        summary = next(row["summary"] for row in reports if row["source"]["id"] == uid)
        assert summary["current"] and summary["usage"]["inputTokens"] == 27 and "Processed" in summary["text"]
        assert command("worker", "list")["total"] == 2
        command("agent", "report", "--id", uid, "--status", "completed", "--sequence", "2",
                "--summary", "Approved", "--output", "Keep this result separate")
        assert "Keep this result separate" not in command("worker", "preview", "--json", "-", stdin=options)["message"]
        assert "Keep this result separate" in command("worker", "preview", "--json", "-", stdin=dict(options, includeResult=True))["message"]
        assert command("worker", "list", "--active", "true")["total"] == 1
        for modern in (False, True):
            with mcp() as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "summary", "version": "1"},
                                             "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_worker_preview"]["annotations"]["readOnlyHint"]
                assert "daymark_worker_summarize" not in tools
                call = {"name": "daymark_worker_list", "arguments": {"task": task["id"]}}
                rows = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]["items"]
                previous = next(row["summary"] for row in rows if row["source"]["id"] == uid)
                assert not previous["current"] and "text" not in previous
        print("Worker summary context isolation, stale updates, usage, repeat protection and read-only MCP passed.")
    finally:
        server.shutdown()
        server.server_close()

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-status-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
