"""Exercise read-only digest previews on local fixtures. No network requests."""
import json
import os
import pathlib
import tempfile

from integration import LEGACY, command, mcp


def check():
    repository = {"id": 42, "full_name": "sample/paper", "description": "문서 editor",
                  "html_url": "https://github.com/sample/paper", "language": "Swift"}
    filters = {"action": "githubStars", "source": "test", "moreSources": ["paper"],
               "include": ["문서", "editor"], "matchAll": True, "exclude": ["sponsored"],
               "languages": ["Swift"], "maximum": 5}
    job = command("routine", "add", "--json", "-", stdin=dict(
        filters, title="My stars", enabled=False, weekdays="08:00", zone="Asia/Seoul"))
    assert job["feedRule"]["languages"] == ["Swift"] and not job["enabled"]
    assert not {"sourceMemory", "linkMemory", "knownEntries"}.intersection(job)
    bodies = [json.dumps([repository]), json.dumps([repository, dict(repository, id=12, language="Java")])]
    replay = {"id": job["id"], "samples": bodies}
    sample = command("routine", "sample", "--json", "-", stdin=replay)
    assert not sample["fetched"] and sample["kept"] == 1
    assert sample["sources"][1]["duplicates"] == sample["sources"][1]["filtered"] == 1
    assert sample["items"][0]["article"]["language"] == "Swift"
    assert command("routine", "sample", "--json", "-", stdin=dict(filters, samples=bodies)) == sample
    assert command("routine", "sample", "--json", "-", stdin=dict(replay, languages=["Rust"]))["kept"] == 0
    command("routine", "sample", "--json", "-", stdin=dict(replay, source="another"), fails=True)
    command("routine", "sample", "--json", "-", stdin=dict(replay, fetch=True), fails=True)
    command("routine", "preview", "--id", job["id"], "--fetch", "false", fails=True)
    command("routine", "add", "--title", "Invalid", "--action", "feed", "--daily", "09:00",
            "--source", "https://example.org/feed", "--moreSources", "https://invalid.org/rss?key=private",
            fails=True)
    for modern in [False, True]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "feeds", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            tools = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert "daymark_routine_preview" not in tools
            assert tools["daymark_routine_sample"]["annotations"]["readOnlyHint"]
            result = pipe.ask("tools/call", {"name": "daymark_routine_sample", "arguments": replay},
                              modern=modern)["result"]
            assert result["structuredContent"] == sample
    assert command("routine", "list")["items"] == [job]
    assert command("routine", "history")["total"] == 0
    assert command("note", "list")["total"] == 0
    print("Feed filters, overlapping stars, offline samples and both read-only MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-feeds-") as root:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(root) / "test.sqlite")
        check()
