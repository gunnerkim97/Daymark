"""Separate local processes contend for exact paths on one synthetic board."""
import base64
import concurrent.futures
import hashlib
import json
import os
import pathlib
import secrets
import sqlite3
import subprocess
import tempfile
import uuid
from integration import BINARY, LEGACY, command, mcp


def identifier():
    return str(uuid.uuid4()).upper()


def seed(board, runs, passes):
    """Stand in for the desktop's explicit authorizations. No CLI can issue these."""
    slots = []
    for run, secret in zip(runs, passes):
        worker = {key: run[key] for key in ("id", "provider", "createdAt")}
        data = f"daymark-file-claim-{board}-{run['id']}-{secret}".encode()
        verifier = base64.b64encode(hashlib.sha256(data).digest()).decode()
        slots.append(dict(worker=worker, revision=identifier(), verifier=verifier))
    record = dict(id=board, revision=identifier(), name="Private board", sharesCounts=False, slots=slots)
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT INTO records(kind,id,json) VALUES('fileClaimBoard',?,?)", (board, json.dumps(record)))


def exchange(board, run, secret, verb="status", fails=False, **kwargs):
    arguments = dict(board=board, run=run["id"], **kwargs)
    env = dict(os.environ, DAYMARK_CLAIM_PASS=secret)
    result = subprocess.run([BINARY, "claim", verb, "--json", "-"], env=env, input=json.dumps(arguments),
                            text=True, capture_output=True, timeout=15)
    assert secret not in result.stdout + result.stderr
    if fails:
        assert result.returncode != 0 and not result.stdout
        return json.loads(result.stderr)["error"]
    assert result.returncode == 0, result.stderr
    return json.loads(result.stdout)


def mcp_counts(expected):
    for modern in (True, False):
        for flags in [[], ["--write"]]:
            with mcp(*flags) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "clientInfo": {"name": "claims", "version": "1"},
                                            "capabilities": {}}, modern=False)
                    pipe.send("notifications/initialized", rpc_id=None, modern=False)
                tools = pipe.ask("tools/list", modern=modern)["result"]["tools"]
                assert {t["name"] for t in tools if t["name"].startswith("daymark_claim_")} == {"daymark_claim_counts"}
                request = {"name": "daymark_claim_counts", "arguments": {}}
                result = pipe.ask("tools/call", request, modern=modern)["result"]
                assert result["structuredContent"] == expected
                assert all(term not in str(result) for term in ("Private", "Panel.swift", "Atlas", "Oak"))
                forbidden = {"name": "daymark_claim_status", "arguments": {}}
                denied = pipe.ask("tools/call", forbidden, modern=modern)
                assert "error" in denied or denied["result"].get("isError")


def check():
    runs = [command("agent", "begin", "--title", "Private task", "--agent", agent) for agent in ("Atlas", "Oak", "Wren")]
    board = identifier()
    passes = [base64.b64encode(secrets.token_bytes(32)).decode() for _ in runs]
    seed(board, runs, passes)
    atlas, oak, wren = [(board, run, token) for run, token in zip(runs, passes)]
    command("claim", "status", "--board", board, "--run", runs[0]["id"], fails=True)
    bad = exchange(board, runs[0], passes[1], fails=True)
    assert bad == exchange(identifier(), runs[0], passes[0], fails=True)
    revs = [exchange(*args)["revision"] for args in (atlas, oak, wren)]
    for path in ("../a", "A\n\na", "A\nA", "/absolute"):
        exchange(*atlas, "submit", revision=revs[0], purpose="Private change", paths=path, fails=True)
    assert exchange(*atlas)["revision"] == revs[0]
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        jobs = [pool.submit(exchange, *args, "submit", revision=revs[i], purpose=f"Private change {i}",
                            paths=f"Panel.swift\nName, {i}.swift\n") for i, args in enumerate((atlas, oak))]
        replies = [job.result() for job in jobs]
    assert sum("held" in r for r in replies) == sum("waiting" in r for r in replies) == 1
    win = next(i for i, reply in enumerate(replies) if "held" in reply)
    lose = 1 - win
    winner, loser = [(atlas, oak)[i] for i in (win, lose)]
    assert f"Private change {win}" not in str(replies[lose])
    assert replies[lose]["conflicts"] == [{"requested": "Panel.swift", "reason": "exact"}]
    assert exchange(*loser) == replies[lose]
    exchange(*winner, "release", revision=revs[win], fails=True)
    extra = exchange(*wren, "submit", revision=revs[2], purpose="Private change", paths=f"Name, {lose}.swift")
    assert extra["held"]["paths"] == [f"Name, {lose}.swift"]
    empty = dict(repositories=0, owners=0, files=0, blocked=0, ready=0, review=0)
    assert command("claim", "counts") == empty
    mcp_counts(empty)
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        row = db.execute("SELECT json FROM records WHERE kind='fileClaimBoard' AND id=?", (board,)).fetchone()[0]
        assert all(p not in row for p in passes)
        receipt = dict(json.loads(row), sharesCounts=True, revision=identifier())
        db.execute("UPDATE records SET json=? WHERE kind='fileClaimBoard' AND id=?", (json.dumps(receipt), board))
    shared = dict(repositories=1, owners=2, files=3, blocked=1, ready=0, review=0)
    assert command("claim", "counts") == shared
    mcp_counts(shared)
    exchange(*winner, "release", revision=replies[win]["revision"])
    exchange(*wren, "release", revision=extra["revision"])
    assert exchange(*loser)["ready"] and "held" not in exchange(*loser)
    granted = exchange(*loser, "retry", revision=replies[lose]["revision"])
    assert len(granted["held"]["paths"]) == 2
    exchange(*loser, "release", revision=replies[lose]["revision"], fails=True)
    command("agent", "report", "--id", runs[lose]["id"], "--sequence", "1", "--summary", "Done", "--status", "completed")
    exchange(*loser, fails=True)
    assert command("claim", "counts")["review"] == 1
    print("File claims passed independent clients, revision checks, private scope and both counts-only MCP versions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-claims-") as scratch:
        os.environ["DAYMARK_DATABASE"] = str(pathlib.Path(scratch) / "test.sqlite")
        os.environ.pop("DAYMARK_CLAIM_PASS", None)
        check()
