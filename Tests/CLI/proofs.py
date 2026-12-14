"""Synthetic app-created proof. Neither CLI nor MCP can upload or decide."""
import hashlib
import json
import os
import pathlib
import sqlite3
import tempfile
import uuid
from integration import command, mcp, LEGACY


def check():
    assert command("proof", "list")["total"] == 0
    proof = str(uuid.uuid4()).upper()
    revision = str(uuid.uuid4()).upper()
    fixture = {"id": proof, "title": "Compact window", "locale": "ko", "appearance": "dark",
               "original": {"id": revision, "name": "Original", "width": 1220, "height": 1110,
                            "hash": hashlib.sha256(b"unused").hexdigest(), "bytes": 6, "scale": 2,
                            "addedAt": "2026-11-20T15:00:00Z"}, "revisions": [], "issues": []}
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT INTO records(kind,id,json) VALUES(?,?,?)", ("visualProof", proof, json.dumps(fixture)))
    assert command("proof", "list")["items"][0]["id"] == proof
    ref = ("--id", proof)
    before = command("proof", "show", *ref)
    op = ("proof", "flag", *ref, "--ifVersion", before["version"], "--x", "1200", "--y", "1100",
          "--title", "Clipped label", "--height", "10", "--expected", "Private guidance")
    command(*op, "--revision", proof, "--width", "20", fails=True)
    command(*op, "--revision", revision, "--width", "21", fails=True)
    change = command(*op, "--revision", revision, "--width", "20")
    command(*op, "--revision", revision, "--width", "20", fails=True)
    assert change["open"] == 1
    after = command("proof", "show", *ref)
    assert after["issues"][0]["id"] == change["issue"]
    assert after["issues"][0]["region"] == {"x":1200,"y":1100,"width":20,"height":10}
    assert "Private guidance" not in str(after) and "png" not in str(after)
    assert "Private guidance" in str(command("proof", "show", *ref, "--expected", "true"))
    for modern in [True, False]:
        with mcp() as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "proof", "version": "1"},
                                        "capabilities": {}}, modern=False)
                pipe.send("notifications/initialized", rpc_id=None, modern=False)
            names = {x["name"] for x in pipe.ask("tools/list", modern=modern)["result"]["tools"]}
            assert {x for x in names if x.startswith("daymark_proof_")} == {"daymark_proof_list", "daymark_proof_show"}
            result = pipe.ask("tools/call", {"name": "daymark_proof_show", "arguments": {"id": proof}}, modern=modern)
            assert result["result"]["structuredContent"] == after
    print("Proof coordinates, version checks, guidance opt-in and read-only MCP passed.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-proofs-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        check()
