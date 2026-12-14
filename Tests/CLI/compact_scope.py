"""Keep compact MCP open through scope changes. All data lives in disposable workspaces."""
import json
import os
from pathlib import Path
import tempfile

from compact import FETCH, call, find
from integration import LEGACY, MODERN, command, mcp
from mcp_presets import handshake
from memory import new, put


def check(modern):
    def add(name, stock):
        project = command("project", "add", "--name", name)["id"]
        task = command("task", "add", "--title", "Review paper", "--project", project)["id"]
        note = command("note", "add", "--task", task, "--title", "표지",
                       "--body", f"Cover uses {stock}.")
        return project, task, note["id"]

    protocol = MODERN if modern else LEGACY
    own, task, source = add("Edition", "Saffron")
    other, _, hidden = add("Reprint", "Lavender")
    settings = dict(id="00000000-0000-4000-8000-000000000029", enabled=True,
                    providers=["projects", "tasks", "library"], exclusions=[], approved=[],
                    allowTools=True, toolProjectID=own, allowProposals=False, autoBrief=False,
                    offerConsolidation=False, budget=2000, revision=new(), indexOnLoopback=False,
                    embedding=dict(provider="off", service=dict(endpoint="http://127.0.0.1:8765/v1",
                                   model="fixture", revision="v1", dimension=384, template="e5", pooling="mean")))
    put("memoryPolicy", settings)
    preview = "daymark_agent_preview"
    start = "daymark_memory_session_start"
    params = dict(prompt="Review the paper", task=task)
    for granted, tools in [(False, preview), (False, preview + ",daymark_memory_evidence"),
                           (True, preview + "," + start)]:
        with mcp("--compact", "--tools", tools) as pipe:
            handshake(pipe, modern)
            assert find(pipe, modern, query=start)["total"] == int(granted)

            def request(flag):
                return call(pipe, modern, FETCH, dict(name=preview, arguments=dict(params, memory=flag)))

            assert "Review the paper" in request(False)["structuredContent"]["message"]
            error = request(True)
            assert error["isError"] and "Saffron" not in str(error) and "Lavender" not in str(error)
            # After the selected-operation check there is still no approved connection.
            expected = "approved for that project" if granted else start
            assert expected in error["content"][0]["text"]
    print(protocol, "Agent preview checked session_start access separately from connection consent.")

    with mcp("--preset", "memory", "--compact") as pipe:
        handshake(pipe, modern)
        blocked = ["Lavender", hidden]

        def read(action, deny=False, **args):
            result = call(pipe, modern, FETCH, dict(name="daymark_memory_" + action, arguments=args))
            assert result["isError"] == deny, (action, result)
            assert all(value not in str(result) for value in blocked), (action, result)
            return result.get("structuredContent")

        query = dict(query="Cover", numbered=True, bytes=1450, budget=500, limit=6)
        read("session_start", project=other, deny=True, **query)
        first = read("session_start", **query)  # No project parameter. The configured restriction still applies.
        line = next(json.loads(row) for row in first["context"].splitlines()[1:] if "Saffron" in row)
        receipt = first["receipt"]
        position = int(line["id"])
        reference = dict(receipt=receipt, position=position)
        read("evidence", project=other, deny=True, **reference)
        result = read("evidence", project=own, **reference)
        quote, = result["items"]
        assert quote["source"]["id"] == source and quote["quote"] == "Cover uses Saffron."
        fact = dict(fact=result["fact"]["id"], revision=result["fact"]["revision"])
        assert read("evidence", **fact)["items"] == [quote]
        assert read("changes", receipt=receipt)["changes"] == []
        print(protocol, "Compact session_start returned", first["count"], "rows in", len(first["context"].encode()),
              "bytes. Evidence position", position, "resolved to", quote["quote"])

        command("note", "update", "--id", source, "--tags", "비공개")
        blocked.extend(["Saffron", source, fact["fact"]])
        read("evidence", deny=True, **reference)
        read("evidence", deny=True, **fact)
        assert {"position": position, "status": "unavailable"} in read("changes", receipt=receipt)["changes"]
        assert read("explain", receipt=receipt)["changed"]
        updated = read("session_start", reuse=receipt, **query)
        assert position in updated["dropped"]
        print(protocol, "Withdrawn note denied by position and revision. Reuse dropped", updated["dropped"])

        # Keep a fresh Edition citation eligible. The next change affects only project scope.
        active = command("note", "add", "--task", task, "--title", "Binding", "--body", "Cover uses Linen.")
        latest = read("session_start", **query)
        index = next(int(json.loads(row)["id"]) for row in latest["context"].splitlines()[1:] if "Linen" in row)
        receipt = latest["receipt"]
        reference = dict(receipt=receipt, position=index)
        current = read("evidence", **reference)
        assert current["items"][0]["source"]["id"] == active["id"]
        fact = dict(fact=current["fact"]["id"], revision=current["fact"]["revision"])
        put("memoryPolicy", dict(settings, toolProjectID=other, revision=new()))
        blocked.extend(["Linen", active["id"], fact["fact"]])
        read("session_start", deny=True, project=own, **query)
        read("evidence", deny=True, **reference)
        read("evidence", deny=True, **fact)
        read("explain", deny=True, receipt=receipt)
        read("changes", deny=True, receipt=receipt)
        read("session_start", deny=True, reuse=receipt, **query)
        blocked = ["Saffron", "Linen", source, active["id"], own]
        fresh = read("session_start", **query)
        assert "Lavender" in fresh["context"]
        assert not read("search", query="Linen")["items"]
        print(protocol, "Switching grants denied five old receipt or revision lookups and selected only Reprint.")
        put("memoryPolicy", dict(settings, toolProjectID=other, allowTools=False, revision=new()))
        blocked.extend(["Lavender", hidden])
        read("explain", deny=True, receipt=fresh["receipt"])
        read("session_start", deny=True, **query)
        print(protocol, "Disabling tools denied new and existing briefings.")


if __name__ == "__main__":
    for revision in (False, True):
        with tempfile.TemporaryDirectory(prefix="daymark-compact-scope-") as tmp:
            os.environ["DAYMARK_DATABASE"] = str(Path(tmp) / "test.sqlite")
            check(revision)
