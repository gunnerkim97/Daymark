"""Exercise read-only thread navigation against a disposable loopback server."""
import http.server
import os
import pathlib
import tempfile
import threading
import uuid

from integration import LEGACY, Model, command, mcp


def check():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model)
    worker = threading.Thread(target=server.serve_forever, daemon=True)
    worker.start()
    try:
        endpoint = f"http://127.0.0.1:{server.server_port}/v1"
        profile = command("agent", "connect", "--provider", "llama.cpp", "--endpoint", endpoint, "--model", "fixture")
        task = command("task", "add", "--title", "Set the print date")

        def send(prompt, parent=None):
            args = {"profile": profile["id"], "task": task["id"], "prompt": prompt}
            if parent:
                args["parent"] = parent
            return command("agent", "run", "--allow-models", "--json", "-", stdin=args)["id"]

        root = send("Choose a cover")
        one = send("First branch", root)
        two = send("Other branch", root)
        nested = send("Interview excerpt", one)
        send("Independent attempt")
        data = command("agent", "thread", "--id", nested)
        assert data["rootID"] == root and data["selectedID"] == nested
        assert data["total"] == 4 and data["branches"] == 2 and "gap" not in data
        assert data["followUpIDs"] == [root, one, nested]
        assert data["historyBoundary"] == "beginning"
        rows = data["items"]
        assert rows[0]["id"] == root and rows[0]["childCount"] == 2
        assert {row["id"] for row in rows} == {root, one, two, nested}
        # Multiple CLI calls can share a timestamp. Ordering ties use UUIDs.
        by_id = {row["id"]: row for row in rows}
        assert by_id[nested]["parentNumber"] == by_id[one]["number"]
        assert by_id[nested]["depth"] == 2
        assert all("prompt" not in row and "output" not in row and "activity" not in row for row in rows)
        first = command("agent", "thread", "--id", two, "--limit", "1")
        assert first["nextOffset"] == 1 and first["items"] == rows[:1]
        last = command("agent", "thread", "--id", one, "--offset", "1")
        assert last["items"] == rows[1:] and "nextOffset" not in last
        preview = command("agent", "preview", "--parent", nested, "--prompt", "Continue")["message"]
        assert "Interview excerpt" in preview and "First branch" in preview
        assert "Other branch" not in preview and "Independent attempt" not in preview
        command("agent", "thread", "--id", str(uuid.uuid4()), fails=True)
        for modern in (False, True):
            with mcp() as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "threads", "version": "1"},
                                            "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_agent_thread"]["annotations"]["readOnlyHint"]
                call = {"name": "daymark_agent_thread", "arguments": {"id": nested}}
                result = pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"]
                assert result == data
        limited = {"profile": profile["id"], "prompt": "Choose a title", "parent": nested, "historyLimit": 1}
        preview = command("agent", "preview", "--parent", nested, "--historyLimit", "1", "--prompt", "Choose a title")
        assert "Interview excerpt" in preview["message"] and "First branch" not in preview["message"]
        command("agent", "preview", "--prompt", "Missing link", "--historyLimit", "1", fails=True)
        command("agent", "preview", "--parent", nested, "--historyLimit", "5", "--prompt", "Invalid", fails=True)
        answer = command("agent", "run", "--allow-models", "--json", "-", stdin=limited)
        assert answer["historyLimit"] == 1 and Model.requests[-1] == preview["message"]
        following = command("agent", "thread", "--id", answer["id"])
        assert following["followUpIDs"] == [answer["id"]] and following["historyBoundary"] == "limited"
        with mcp() as pipe:
            call = {"name": "daymark_agent_preview", "arguments": {"prompt": "Later", "parent": answer["id"], "historyLimit": 4}}
            widened = pipe.ask("tools/call", call)["result"]["structuredContent"]["message"]
            assert "Choose a title" in widened and "Interview excerpt" in widened
            assert "First branch" not in widened and "Choose a cover" not in widened
        assert len(Model.requests) == 6
        print("Conversation branches, history boundaries, pagination and read-only MCP passed.")
    finally:
        server.shutdown()
        server.server_close()
        worker.join(timeout=4)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-conversation-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "thread.sqlite")
        check()
