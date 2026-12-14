"""Synthetic running orders, protected deadlines and human-only show control."""
import os
import pathlib
import tempfile
from integration import LEGACY, command, mcp


def check():
    def run(op, fails=False, **fields):
        return command("show", op, "--json", "-", stdin=fields, fails=fails)

    fields = dict(title="Screening", start="19:00", day="2030-09-14", finish="20:00",
                  text="16 Interview\n10/5 Questions | Host | PRIVATE\n4/2 Reset\n@19:30 30 Film")
    preview = run("propose", **fields)
    assert preview["total"] == 4 and preview["items"][1]["minimumSeconds"] == 300
    assert "PRIVATE" not in str(preview) and "id" not in preview
    assert run("list")["total"] == 0 and run("live") == {"live": False}
    order = run("add", **fields)
    assert order["needsReview"]
    ident = order["id"]
    assert "PRIVATE" not in str(run("plan", id=ident))
    assert run("plan", id=ident, details=True)["items"][1]["direction"] == "PRIVATE"
    assert run("plan", id=ident, limit=1)["nextOffset"] == 1
    assert run("plan", id=ident, offset=3)["items"][0]["title"] == "Film"
    assert run("runs", id=ident)["total"] == 0
    cues = run("plan", id=ident)["items"]
    scenario = dict(id=ident, cue=cues[0]["cue"], seconds=420)
    delay = run("delay", **scenario)
    assert delay["trial"] and delay["savedSeconds"] == 420 and delay["lateAfterCutsSeconds"] == 0
    assert delay["allowanceSeconds"] == 420 and len(delay["items"]) == 2
    assert run("delay", **scenario, protect=[cues[1]["cue"]])["lateAfterCutsSeconds"] == 300
    run("delay", **scenario, protect=[ident], fails=True)
    run("delay", id=ident, cue=cues[0]["cue"], seconds=-1, fails=True)
    assert run("live") == {"live": False} and run("plan", id=ident)["items"] == cues
    run("report", id=ident, run=ident, fails=True)
    run("live", advance=True, fails=True)
    run("add", **fields, approved=True, fails=True)
    run("propose", title="Bad", start="12:51", text="3/5 No", fails=True)
    run("propose", title="Bad", start="25:00", text="Cue", fails=True)
    run("propose", title="Bad", start="11:30", text="@09:00 12 Cue", fails=True)
    run("propose", title="Bad", start="12:00", text="Cue\n" * 201, fails=True)
    run("add", title="Bad", start="12:00", text="10 A", note=ident, fails=True)
    run("add", title="Bad", start="12:00", text="10 A", ifVersion="x", fails=True)
    assert run("list", query="screen")["items"][0]["id"] == ident
    before = os.environ.get("TZ")
    try:
        stamps = []
        for zone in ("America/New_York", "Asia/Seoul"):
            os.environ["TZ"] = zone
            view = run("plan", id=ident)
            assert view["day"] == fields["day"] and view["startMinute"] == 1140
            assert view["deadline"]["lateSeconds"] == 0
            stamps.append(view["items"][0]["plannedStart"])
        assert stamps == ["2030-09-14T23:00:00Z", "2030-09-14T10:00:00Z"]
        os.environ["TZ"] = "America/New_York"
        run("propose", title="Gap", day="2030-03-10", start="02:30", text="10 Cue", fails=True)
    finally:
        if before is None:
            os.environ.pop("TZ", None)
        else:
            os.environ["TZ"] = before
    meeting = command("meeting", "add", "--title", "Postmortem", "--agenda", "### Plan\n- 인사\n- Closing",
                      "--day", "2030-09-15", "--discussion", "PRIVATE DISCUSSION")
    item = run("propose", note=meeting["id"], start="14:00", minutes=6)
    assert item["day"] == "2030-09-15" and item["total"] == 2 and "PRIVATE" not in str(item)
    assert item["items"][0]["seconds"] == 360 and item["items"][0]["title"] == "인사"
    command("meeting", "update", "--id", meeting["id"], "--agenda", "- Changed")
    run("add", note=meeting["id"], start="14:00", ifVersion=item["meetingVersion"], fails=True)
    draft = run("add", note=meeting["id"], start="14:00")
    assert draft["needsReview"] and "PRIVATE" not in str(draft)
    assert run("list", limit=1)["nextOffset"] == 1
    for modern in (False, True):
        for writable in (False, True):
            with mcp(*(["--write"] if writable else [])) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "show", "version": "1"},
                                             "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                catalog = {row["name"]: row for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
                assert ("daymark_show_add" in catalog) == writable
                for read in ("list", "plan", "runs", "report", "delay", "live", "propose"):
                    assert catalog["daymark_show_" + read]["annotations"]["readOnlyHint"]
                for control in ("start", "go", "hold", "recover", "advance", "approve", "apply"):
                    assert "daymark_show_" + control not in catalog

                def call(op, **params):
                    request = {"name": "daymark_show_" + op, "arguments": params}
                    return pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"]
                assert call("live") == {"live": False}
                assert call("delay", **scenario)["savedSeconds"] == 420
                assert call("plan", id=ident)["items"][1]["minimumSeconds"] == 300
                assert call("propose", **fields)["deadline"]["title"] == "Film"
                if writable:
                    assert call("add", **fields)["needsReview"]
    print("Running orders, agenda copies, two time zones and read-only show control passed both MCP revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-show-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(folder) / "test.sqlite")
        check()
