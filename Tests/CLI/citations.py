"""Inspect citations without returning research passages by default."""
import os
import pathlib
import tempfile
from integration import command, mcp


def check():
    first = command("note", "add", "--title", "Conversation", "--body", "Private recording.")
    second = command("note", "add", "--title", "Survey", "--body", "Private table.")
    q = command("research", "add", "--json", "-", stdin={"title": "Which time?", "sources": [first["id"], second["id"]]})
    rid = q["id"]
    call = ("research", "citations", "--id", rid)
    command(*call, fails=True)
    issue = command(*call, "--answer", "Timing [3] and conflict [?1].")
    assert issue["unresolved"] == 2 and "digest" not in issue
    command("research", "answer", "--id", rid, "--answer", "Timing [3]", fails=True)
    text = "오전 [1]. Original draft [2, p. 4]."
    report = command(*call, "--answer", text, "--limit", "1")
    assert report["references"]["total"] == 2 and report["sourcesCited"] == 2
    assert "Original draft" not in str(report) and "Private" not in str(report)
    excerpt = command(*call, "--answer", text, "--offset", "1", "--excerpts", "true")
    row = excerpt["references"]["items"][0]
    assert row["page"] == 4 and row["sourceID"] == second["id"] and "Original draft" in row["excerpt"]
    assert excerpt["digest"] == report["digest"]

    save = ("research", "answer", "--id", rid, "--answer", text)
    command("note", "update", "--id", second["id"], "--body", "New private table.")
    command(*save, "--digest", report["digest"], fails=True)
    fresh = command(*call, "--answer", text)
    assert fresh["digest"] != report["digest"]
    command(*save, "--digest", fresh["digest"])
    command("note", "update", "--id", first["id"], "--title", "Revised interview")
    current = command(*call)
    assert current["changedSources"] == 1 and current["references"]["items"][0]["status"] == "edited"
    assert not current["draft"] and "digest" not in current
    with mcp() as pipe:
        name = "daymark_research_citations"
        tools = {row["name"]: row for row in pipe.ask("tools/list")["result"]["tools"]}
        assert tools[name]["annotations"]["readOnlyHint"] and "daymark_research_answer" not in tools
        data = pipe.ask("tools/call", {"name": name, "arguments": {"id": rid}})["result"]["structuredContent"]
        assert data == current
    print("Citation review, optional passages, missing sources, guarded answer revisions and MCP checks passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-citations-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
