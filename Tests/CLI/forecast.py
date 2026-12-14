"""Compare aggregate headroom with a continuous opening, without scheduling."""
import os
import pathlib
import tempfile
from integration import command, mcp


def check():
    day = "2040-12-12"
    def add(name, **args):
        return command("task", "add", "--json", "-", stdin=dict(title=name, **args))

    add("Morning call", day=day, time="09:30", duration=30)
    add("Lunch", day=day, time="11:00", duration=60)
    pre = add("Ask a colleague", duration=15)
    add("Send the quote", duration=15, deadline=day, prerequisites=[pre["id"]])
    add("Unrelated inbox", duration=60)
    add("Long review", day=day, duration=150, notes="private context")
    add("On hold", day=day, duration=30, stage="hold")
    before = command("task", "list")
    args = dict(day=day, days=2, start="09:00", end="13:00", deadline=day, minutes=90, limit=1)
    view = command("plan", "forecast", "--json", "-", stdin=args)
    assert not view["includesAppleCalendar"] and "private context" not in str(view)
    assert view["excludedInboxCount"] == 1
    assert view["projectedTasks"] == 2 and view["projectedMinutes"] == 30
    assert view["reservedMinutes"] == 90 and view["openMinutes"] == 360
    assert view["concerns"]["total"] == 2 and view["concerns"]["nextOffset"] == 1
    assert view["days"][0]["openMinutes"] == 120
    assert view["trial"]["longestMinutes"] == 60 and not view["trial"]["fits"]
    assert view["trial"]["nextAfterDeadline"] == {"day": "2040-12-13", "minute": 540}
    alt = command("plan", "forecast", "--json", "-", stdin=dict(args, minutes=60, offset=1))
    assert alt["trial"]["opening"] == {"day": day, "minute": 600}
    assert alt["concerns"]["items"] != view["concerns"]["items"]
    assert len(command("plan", "forecast")["days"]) == 7
    for bad in [dict(args, minutes=0), dict(args, days=32), dict(args, deadline="2040-12-14"),
                dict(day=day, deadline=day), dict(args, days=0)]:
        command("plan", "forecast", "--json", "-", stdin=bad, fails=True)
    with mcp() as pipe:
        name = "daymark_plan_forecast"
        tools = {row["name"]: row for row in pipe.ask("tools/list")["result"]["tools"]}
        assert tools[name]["annotations"]["readOnlyHint"]
        result = pipe.ask("tools/call", {"name": name, "arguments": args})["result"]["structuredContent"]
        assert result["trial"] == view["trial"]
    assert command("task", "list") == before
    print("Forecast commitments, fragmented openings, held tasks, alternate day and read-only MCP passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-forecast-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
