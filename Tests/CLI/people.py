"""One personal directory, isolated local storage and two MCP protocols."""
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp


def check():
    def run(operation, fails=False, **fields):
        return command("people", operation, "--json", "-", stdin=fields, fails=fails)

    first = run("add", name="연주", role="Print studio", context="PRIVATE BACKGROUND", cadence=7, next="2040-04-26")
    ident = first["id"]
    assert "PRIVATE" not in str(first)
    assert run("show", id=ident)["context"] == "PRIVATE BACKGROUND"
    run("add", name="Kim", cadence=366, fails=True)
    run("log", id=ident, channel="meeting", day="tomorrow", ifVersion=first["version"], fails=True)
    logged = run("log", id=ident, channel="meeting", day="2020-05-09", summary="PRIVATE CHECK-IN", ifVersion=first["version"])
    run("log", id=ident, channel="call", ifVersion=first["version"], fails=True)
    assert "PRIVATE" not in str(logged)
    assert run("show", id=ident, section="history")["items"][0]["text"] == "PRIVATE CHECK-IN"
    other = run("add", name="Jean", next="today")
    updated = run("followup", id=ident, ifVersion=logged["version"], title="Check proof", direction="waiting", due="today")
    run("followup", id=ident, title="Bad", direction="promised", fails=True)
    assert run("list", scope="due")["total"] == 2
    assert run("list", query="studio", scope="waiting")["items"][0]["id"] == ident
    assert run("list", limit=1)["nextOffset"] == 1
    assert run("list", scope="due", on="2040-04-26")["items"][0]["matchingReasons"] == ["contact"]
    assert "PRIVATE" not in str(run("list")) and "Check proof" not in str(run("list"))
    assert "PRIVATE" not in str(run("show", id=ident, section="open"))
    follow = updated["followUp"]
    run("task", id=other["id"], followUp=follow, ifVersion=other["version"], fails=True)
    created = run("task", id=ident, followUp=follow, ifVersion=updated["version"])
    run("task", id=ident, followUp=follow, ifVersion=updated["version"], fails=True)
    assert run("show", id=ident, section="open")["items"][0]["taskID"] == created["createdTask"]
    fresh = run("resolve", id=ident, followUp=follow, ifVersion=created["version"], done=True)
    assert run("show", id=ident, section="open")["total"] == 0
    assert run("show", id=ident, section="resolved")["items"][0]["resolvedAt"].endswith("Z")
    assert "PRIVATE" not in str(command("task", "show", "--id", created["createdTask"]))
    note = command("note", "add", "--title", "PRIVATE TITLE", "--body", "PRIVATE BODY")
    linked = run("link", id=ident, ifVersion=fresh["version"], note=note["id"])
    assert run("show", id=ident, section="links")["items"] == [{"id": note["id"], "kind": "note"}]
    run("link", id=ident, ifVersion=linked["version"], note=note["id"], fails=True)
    removed = run("link", id=ident, ifVersion=linked["version"], note=note["id"], remove=True)
    assert command("note", "show", "--id", note["id"])["title"] == "PRIVATE TITLE"
    old_zone = os.environ.get("TZ")
    try:
        for zone in ("America/New_York", "Asia/Seoul"):
            os.environ["TZ"] = zone
            record = run("show", id=ident)
            assert record["lastContact"] == "2020-05-09" and record["nextContact"] == "2040-04-26"
            assert record["version"] == removed["version"]
    finally:
        if old_zone:
            os.environ["TZ"] = old_zone
        else:
            os.environ.pop("TZ", None)
    meeting = command("meeting", "add", "--title", "Private meeting", "--actions", "Send layouts", "--discussion", "PRIVATE")
    reference = meeting["id"]
    run("actions", id=ident, note=reference, fails=True)
    linked = run("link", id=ident, ifVersion=removed["version"], note=reference)
    review = run("actions", id=ident, note=reference)
    assert "PRIVATE" not in str(review) and review["version"] == linked["version"]
    action = review["items"][0]["id"]
    fields = dict(id=ident, ifVersion=linked["version"], action=action, digest=review["digest"], note=reference, direction="waiting")
    run("collect", linkTask=True, fails=True, **fields)
    command("meeting", "action", "--id", reference, "--title", "Review another layout")
    run("collect", fails=True, **fields)
    fresh = run("actions", id=ident, note=reference)
    fields["digest"] = fresh["digest"]
    received = run("collect", **fields)
    run("collect", fails=True, **fields)
    assert run("actions", id=ident, note=reference)["items"][0]["status"] == "tracked"
    fields["ifVersion"] = received["version"]
    run("collect", fails=True, **fields)
    action = run("show", id=ident, section="open")["items"][0]
    assert action["meetingSource"]["noteID"] == reference and action["direction"] == "waiting"
    run("link", id=ident, ifVersion=received["version"], note=reference, remove=True)
    assert "meetingSource" not in run("show", id=ident, section="open")["items"][0]
    for modern in (False, True):
        for write in (False, True):
            with mcp(*(["--write"] if write else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "people", "version": "1"},
                                             "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                catalog = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                for read in ("list", "show", "actions"):
                    assert catalog["daymark_people_" + read]["annotations"]["readOnlyHint"]
                for op in ("add", "update", "log", "followup", "resolve", "link", "task", "collect"):
                    assert ("daymark_people_" + op in catalog) == write

                def call(name, **params):
                    request = {"name": "daymark_people_" + name, "arguments": params}
                    return pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"]
                assert "PRIVATE" not in str(call("list"))
                assert "PRIVATE" not in str(call("show", id=ident, section="resolved"))
                assert call("show", id=ident, section="history")["items"][0]["text"] == "PRIVATE CHECK-IN"
                if write:
                    old = call("show", id=other["id"])["version"]
                    result = call("update", id=other["id"], ifVersion=old, role="Editor" if modern else "Writer")
                    assert result["version"] != old
    print("People summaries, private conversations, linked tasks, stale edits and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-people-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(folder) / "test.sqlite")
        check()
