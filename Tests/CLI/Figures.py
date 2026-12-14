"""A private figure review must never change the public search or backup inventory."""
import base64
import hashlib
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid

from integration import LEGACY, command, mcp


def check():
    before = command("workspace", "backup")
    private = "OrchardLetterpress"
    source, draft = "초판 2만 5천 부", "First printing 2,500 copies"
    digest = hashlib.sha256(("figures/1\0" + source + "\0" + draft).encode()).digest()
    record = dict(id=str(uuid.uuid4()).upper(), revision=str(uuid.uuid4()).upper(), title=private,
                  original=source, draft=draft, approvals=["copies"], updated="2026-11-20T12:05:00Z",
                  decisions=[dict(address={"original": 0, "draft": 0}, confirmed=True, note="Intentional reduction")],
                  textVersion=base64.b64encode(digest).decode())
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT INTO records(kind,id,json) VALUES(?,?,?)", ("figureReview", record["id"], json.dumps(record)))
    assert command("workspace", "backup") == before
    assert command("workspace", "search", "--query", private)["count"] == 0
    for modern in [False, True]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "figures", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {row["name"] for row in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert not any(name.startswith(("daymark_figure_", "daymark_figures_")) for name in names)
            for name, args in [("daymark_workspace_backup", {}), ("daymark_workspace_search", {"query": private})]:
                result = pipe.ask("tools/call", {"name": name, "arguments": args}, modern=modern)["result"]
                assert not result.get("isError"), result
                if args:
                    assert result["structuredContent"]["count"] == 0
                else:
                    assert result["structuredContent"] == before
                assert all(value not in json.dumps(result, ensure_ascii=False) for value in
                           [record["id"], record["revision"], "Intentional reduction", source, draft, record["textVersion"]])
    print("Bilingual figures stayed out of CLI and MCP search, tools and backup counts on both protocol revisions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-figures-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
