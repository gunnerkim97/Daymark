"""Compare synthetic answers locally and send reviewed excerpts to a loopback fixture."""
import http.server
import os
import pathlib
import tempfile
import threading
from integration import LEGACY, Model, command, mcp


def worker(task, name, output, *usage):
    uid = command("agent", "begin", "--title", "Private title", "--agent", name, "--task", task)["id"]
    command("agent", "report", "--id", uid, "--sequence", "1", "--status", "completed",
            "--summary", "Private summary", "--output", output, *usage)
    return uid


def check():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Model)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        endpoint = f"http://127.0.0.1:{server.server_port}/v1"
        profile = command("agent", "connect", "--provider", "omlx", "--endpoint", endpoint, "--model", "fixture")
        task = command("task", "add", "--title", "Private task")["id"]
        first = worker(task, "Private reviewer", "안녕🧑🏽‍🎨Shortlist PRIVATE", "--inputTokens", "7", "--outputTokens", "4")
        second = worker(task, "Private designer", "Review proofs")
        third = worker(task, "Private observer", "PRIVATE excluded")
        other = worker(command("task", "add", "--title", "Another")["id"], "Other", "Wrong task")
        selected = [first + ":3:9", second]
        report = command("compare", "show", "--answers", ",".join(selected))
        assert [a["text"] for a in report["answers"]] == ["Shortlist", "Review proofs"]
        assert [a["label"] for a in report["answers"]] == ["A", "B"]
        assert report["answers"][0]["link"] == "daymark://run/" + first.lower()
        assert report["usage"] == {"answers": 2, "metered": 1, "priced": 0, "totalTokens": 11}
        found = command("compare", "show", "--answers", ",".join(selected), "--find", "SHORT")
        assert [row["matchCount"] for row in found["answers"]] == [1, 0]
        unknown = command("compare", "show", "--answers", ",".join([second, third]))
        assert "totalTokens" not in unknown["usage"] and "estimatedCostUSD" not in unknown["usage"]
        for bad in ([first], [first, first], [first, other], [first + ":-1:2", second],
                    [first + ":0", second], [second + ":0:2501", third]):
            command("compare", "show", "--json", "-", stdin={"answers": bad}, fails=True)
        options = {"answers": selected, "profile": profile["id"], "goal": "decision", "focus": "Check timing"}
        preview = command("compare", "preview", "--json", "-", stdin=options)
        message = preview["message"]
        assert "Private" not in message and "PRIVATE" not in message and first not in message
        assert "Review proofs" in message and "Shortlist" in message and "Check timing" in message
        assert preview["destination"] == endpoint and preview["model"] == "fixture"
        reviewed = dict(options, digest=preview["digest"])
        command("compare", "send", "--json", "-", stdin=reviewed, fails=True)
        for bad in (dict(reviewed, focus="Other"), dict(reviewed, answers=selected[::-1]),
                    dict(reviewed, answers=[first, second]), dict(reviewed, goal="actions")):
            command("compare", "send", "--allow-models", "--json", "-", stdin=bad, fails=True)
        for modern in (False, True):
            with mcp() as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "comparison", "version": "1"},
                                             "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = {tool["name"]: tool for tool in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert tools["daymark_compare_show"]["annotations"]["readOnlyHint"]
                assert tools["daymark_compare_preview"]["annotations"]["readOnlyHint"]
                assert "daymark_compare_send" not in tools
                call = {"name": "daymark_compare_show", "arguments": {"answers": selected}}
                assert pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"] == report
                call = {"name": "daymark_compare_preview", "arguments": options}
                assert pipe.ask("tools/call", call, modern=modern)["result"]["structuredContent"] == preview
                call = {"name": "daymark_compare_send", "arguments": reviewed}
                assert "error" in pipe.ask("tools/call", call, modern=modern)
        with mcp("--write") as pipe:
            assert "daymark_compare_send" not in {tool["name"] for tool in pipe.ask("tools/list")["result"]["tools"]}
        assert not Model.requests
        result = command("compare", "send", "--allow-models", "--json", "-", stdin=reviewed)
        run = result["run"]
        assert run["usage"]["inputTokens"] == 27 and run["status"] == "completed"
        assert [ref["runID"] for ref in run["comparison"]["references"]] == [first, second]
        references = run["comparison"]["references"]
        assert [r["text"] for r in references] == ["Shortlist", "Review proofs"]
        assert all(r["state"] == "current" and "fingerprint" not in r for r in references)
        assert "digest" not in run["comparison"]
        listed = next(r for r in command("agent", "list")["items"] if r["id"] == run["id"])
        assert "text" not in listed["comparison"]["references"][0]
        assert "taskID" not in run and command("worker", "list")["total"] == 4
        command("worker", "preview", "--id", run["id"], "--profile", profile["id"], fails=True)
        with mcp("--write", "--allow-models") as pipe:
            assert pipe.ask("tools/call", call)["result"]["isError"]
        assert Model.requests == [message]
        print("Local answer comparison, reviewed selection, synthesis isolation, usage and MCP access passed.")
    finally:
        server.shutdown()
        server.server_close()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-comparison-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
