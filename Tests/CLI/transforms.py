"""Transform rules can only see the supplied cells, even over a shared MCP pipe."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from integration import command, mcp, LEGACY


def check():
    assert command("transform", "list") == {"items": [], "total": 0}
    data = "Ticket,Name,Pickup\n007,Hana,007\n014,민서,028\n000,🧑🏽‍🎨,901\n123,,458"
    ask = {"example": "Hana / 007", "data": data}
    def infer(**kwargs):
        return command("transform", "infer", "--json", "-", stdin=dict(ask, **kwargs))

    report = infer()
    assert report["record"] == 3 and report["requiresChoice"]
    assert len(report["rules"]) == len(report["options"]) == 2
    for option in report["options"]:
        if option["value"] == "민서 / 028":
            selection = option["choices"][0]
    results = infer(choice=selection, limit=3)
    assert results["total"] == 4 and results["nextOffset"] == 3
    assert results["items"][2]["value"] == "🧑🏽‍🎨 / 901" and results["warnings"] == 1
    assert infer(choice=selection, offset=3)["items"][0]["missing"] == ["Name"]
    assert infer(example="Hana")["items"][0]["value"] == "Hana"
    for update in [dict(choice=5), dict(data="wrong"), dict(record=1),
                   dict(example="Hana loves 007"), dict(data="N\n" + "a"*32768), dict(separator="pipe")]:
        command("transform", "infer", "--json", "-", stdin=dict(ask, **update), fails=True)
    identity = str(uuid.uuid4()).upper()
    row = {"id": identity, "pattern": results["pattern"], "name": "Pickup labels"}

    def share(enabled):
        row["shared"] = enabled
        with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
            db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)",
                       ("transformRule", identity, json.dumps(row)))
    preview = {"id": identity, "data": "Pickup\tName\n012\tIra\n032\t=7\n045\tIra\n012\tIra", "separator": "tab"}
    share(False)
    assert command("transform", "list")["total"] == 0
    command("transform", "preview", "--json", "-", stdin=preview, fails=True)
    share(True)
    assert command("transform", "list")["items"] == [row]
    assert "Hana" not in json.dumps(row)
    applied = command("transform", "preview", "--json", "-", stdin=preview)
    assert applied["warnings"] == 1 and applied["duplicates"] == 2
    assert applied["items"][0]["value"] == "Ira / 012"
    assert applied["items"][1]["caution"] == "formula"
    assert applied["items"][3]["duplicate"]
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "transform", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {x["name"] for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {x for x in names if x.startswith("daymark_transform_")} == {
                "daymark_transform_infer", "daymark_transform_list", "daymark_transform_preview"}
            def call(tool, args):
                request = {"name": "daymark_transform_" + tool, "arguments": args}
                return pipe.ask("tools/call", request, modern=modern)["result"]
            assert call("list", {})["structuredContent"]["items"] == [row]
            assert call("infer", ask)["structuredContent"] == report
            assert call("preview", preview)["structuredContent"] == applied
            share(False)
            assert call("list", {})["structuredContent"]["total"] == 0
            assert call("preview", preview)["isError"]
            share(True)
    print("Transform disambiguation, explicit records, spreadsheet review, tool privacy and both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-transforms-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
