"""Read and select one task's reviewed alternative start."""
import os
import pathlib
import tempfile
from integration import command, mcp


def check():
    day = "2040-12-12"

    def add(title, **args):
        return command("task", "add", "--json", "-", stdin=dict(title=title, **args))

    item = add("Make a proof", day=day, time="10:30", duration=45, notes="never in time options",
               tags=["draft"], deadline=day)
    add("Call", day=day, time="10:15", duration=45)
    before = command("task", "list")
    args = dict(id=item["id"], day=day, end="13:00")
    report = command("plan", "options", "--json", "-", stdin=args)
    assert not report["includesAppleCalendar"] and "never in time options" not in str(report)
    assert len(report["days"]) == 7 and report["days"][1]["status"] == "pastDeadline"
    assert report["openings"]["total"] == 2
    early, later = report["openings"]["items"]
    assert early["from"] == 540 and early["latestStart"] == early["suggested"] == 570
    assert later["suggested"] == 660 and later["finish"] == 705
    assert later["digest"] != early["digest"]
    alternate = command("plan", "options", "--json", "-", stdin=dict(args, offset=1, limit=1))
    assert alternate["openings"]["items"] == [later]
    assert command("task", "list") == before
    with mcp() as pipe:
        tools = {row["name"]: row for row in pipe.ask("tools/list")["result"]["tools"]}
        assert tools["daymark_plan_options"]["annotations"]["readOnlyHint"]
        assert "daymark_plan_place" not in tools
        response = pipe.ask("tools/call", {"name": "daymark_plan_options", "arguments": args})
        assert response["result"]["structuredContent"]["openings"] == report["openings"]

    def place(row, fails):
        return command("plan", "place", "--json", "-", stdin=dict(args, digest=row["digest"]), fails=fails)

    add("Added by another writer", day=day, time="11:00", duration=30)
    place(later, True)
    assert command("task", "show", "--id", item["id"])["minute"] == 630
    assert place(early, False)["minute"] == 570
    place(early, True)
    saved = command("task", "show", "--id", item["id"])
    assert saved["minute"] == 570 and saved["tags"] == item["tags"] and saved["notes"] == item["notes"]
    print("Time options, model privacy, review identity, busy slots and exact placement passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-options-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
