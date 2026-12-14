"""A desktop-only disclosure grants a particular frozen projection."""
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from integration import command, mcp, LEGACY


def check():
    assert command("table", "list") == {"items": [], "total": 0}
    def identity():
        return str(uuid.uuid4()).upper()
    source, book, finding, note = [identity() for _ in range(4)]
    data = {
        "id": book, "title": "Private table",
        "original": {"added": "2026-01-10T03:00:00Z", "id": source, "digest": "a"*64,
                     "columns": ["Season","Responses","Private column"], "bytes": 124, "rows": 9, "separator": "comma"},
        "versions": [],
        "findings": [{"id": finding, "title": "Spring survey", "sourceID": source,
                      "query": {"statistic": "sum", "group": "Season", "grouping": "value", "mark": "point",
                                "measure": "Responses", "filter": {"column":"Private column", "condition":"equals", "value":"Private code"}},
                      "group": "Spring", "total": "60.5", "count": 4, "excluded": 1, "filtered": 2, "noteID": note,
                      "marks": [{"key": "Spring", "value": "60.5", "count": 4}], "shared": False}]}
    def share(allowed):
        data["findings"][0]["shared"] = allowed
        with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
            db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES(?,?,?)", ("tableWorkbook", book, json.dumps(data)))
    reveal = ("table", "show", "--id", finding)
    share(False)
    assert command("table", "list")["items"] == []
    command(*reveal, fails=True)
    share(True)
    assert command("table", "list")["total"] == 1
    output = command(*reveal)
    assert output["value"] == "60.5" and output["hasFilter"]
    assert "Private" not in str(output) and note not in str(output)
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "table", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {x["name"] for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {x for x in names if x.startswith("daymark_table_")} == {"daymark_table_list", "daymark_table_show"}
            request = {"name":"daymark_table_show", "arguments":{"id": finding}}
            assert pipe.ask("tools/call", request, modern=modern)["result"]["structuredContent"] == output
            share(False)
            assert pipe.ask("tools/call", request, modern=modern)["result"]["isError"]
            share(True)
    print("Only selected findings, no private fields, and immediate revocation on both MCP revisions passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-lab-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
