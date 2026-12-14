import os
import pathlib
import tempfile
from integration import command, mcp

def check():
    item = command("task", "add", "--title", "원고", "--stage", "hold", "--day", "tomorrow", "--time", "13:30")
    assert item["stage"] == "hold"
    assert command("task", "list", "--status", "hold")["items"][0]["id"] == item["id"]
    assert command("view", "preview", "--state", "hold")["total"] == 1
    new = command("task", "update", "--id", item["id"], "--stage", "doing", "--ifVersion", item["version"])
    assert new["time"] == "13:30" and new["stage"] == "doing" and new["localDay"] == item["localDay"]
    command("task", "update", "--id", item["id"], "--stage", "hold", "--ifVersion", item["version"], fails=True)
    done = command("task", "complete", "--id", item["id"])
    assert done["done"] and done["stage"] == "done"
    command("task", "update", "--id", item["id"], "--stage", "todo", fails=True)
    assert command("task", "list", "--status", "doing")["total"] == 0
    assert command("task", "reopen", "--id", item["id"])["stage"] == "doing"
    with mcp() as client:
        call = {"name": "daymark_task_list", "arguments": {"status": "doing"}}
        response = client.ask("tools/call", call, modern=True)["result"]["structuredContent"]
        assert response["total"] == 1 and response["items"][0]["id"] == item["id"]
    print("Task progress, saved views, stale edits, completion state and read-only MCP passed.")

if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-progress-") as workspace:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(workspace) / "test.sqlite")
        check()
