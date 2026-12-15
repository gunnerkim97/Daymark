"""Actual CLI / MCP calls with a temporary workspace, no network access."""
from integration import LEGACY, command, mcp
import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import uuid


sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts" / "memory"))
from reassemble import assemble


def new():
    return str(uuid.uuid4()).upper()


def put(kind, record):
    with sqlite3.connect(os.environ["DAYMARK_DATABASE"]) as db:
        db.execute("INSERT OR REPLACE INTO records(kind,id,json) VALUES (?,?,?)", (kind, record["id"], json.dumps(record)))


def check():
    command("memory", "stats", fails=True)
    main = "00000000-0000-4000-8000-000000000029"
    settings = dict(id=main, enabled=True, providers=["library", "statements", "diary", "projects", "tasks"],
                    exclusions=[], approved=[], allowTools=True, allowProposals=False, autoBrief=False,
                    offerConsolidation=False, budget=2000, revision=new(), indexOnLoopback=False,
                    embedding=dict(provider="off", service=dict(endpoint="http://127.0.0.1:8765/v1",
                                  model="intfloat/multilingual-e5-small", revision="v1", dimension=384,
                                  template="e5", pooling="mean")))
    put("memoryPolicy", settings)
    first = command("note", "add", "--title", "Transport", "--body", "Mayfair depends on Turquoise.")
    command("note", "add", "--title", "Materials", "--body", "Turquoise uses Cobalt.")
    command("note", "add", "--title", "Other", "--body", "Turquoise does not use Cobalt.")
    put("diaryEntry", {"id": new(), "dayKey": "2026-12-14", "title": "PRIVATE DIARY", "text": "Hidden Lavender", "links": []})
    stats = command("memory", "stats")
    assert stats["sources"] == 3 and stats["conflicts"] == 1, stats
    a = command("memory", "entity", "--name", "mayfair")["items"][0]["id"]
    b = command("memory", "entity", "--name", "Cobalt")["items"][0]["id"]
    path = command("memory", "path", "--start", a, "--end", b)["items"]
    assert len(path) == 2 and path[0]["subject"] == a and path[1]["object"] == b
    request = ("memory", "path", "--start", a, "--end", b)
    mixed = command(*request, "--alternate", "true", "--forward", "true")
    assert mixed["state"] == "found" and mixed["items"][1]["contested"]
    assert mixed["alternate"]["state"] == "noMatch"
    assert command(*request, "--trust", "sourced")["state"] == "noMatch"
    command(*request, "--trust", "invented", fails=True)
    command("note", "add", "--title", "Spring", "--body", "Quail uses Flax.")
    command("note", "add", "--title", "Autumn", "--body", "Quail uses Reed.\nReed uses Flax.")
    q = command("memory", "entity", "--name", "Quail")["items"][0]["id"]
    f = command("memory", "entity", "--name", "Flax")["items"][0]["id"]
    pair = command("memory", "path", "--start", q, "--end", f, "--alternate", "true")
    assert pair["state"] == pair["alternate"]["state"] == "found", pair
    assert [item["objectName"] for item in pair["alternate"]["items"]] == ["Reed", "Flax"]
    hit = command("memory", "search", "--query", "Mayfair")["items"][0]
    history = ("memory", "intervals", "--fact", hit["id"], "--start", "2000-01-01T00:00:00Z",
               "--end", "2100-01-01T00:00:00Z")
    grouped = command(*history)
    assert grouped["included"] == 0 and grouped["omittedSuggestions"] == 1
    history += ("--suggestions", "true")
    spans = command(*history, "--limit", "1")
    assert spans["items"][0]["coverage"] == "gap" and spans["nextOffset"] == 1
    stamp = spans["snapshot"]
    next_page = command(*history, "--offset", "1", "--snapshot", stamp)
    assert next_page["items"] and next_page["usingRecordDates"] > 0
    refs = command(*history, "--at", "2099-12-31T23:59:59Z", "--snapshot", stamp)["items"]
    assert any(row["id"] == hit["id"] and row["usesRecordDate"] for row in refs)
    assert "Mayfair" not in str(refs) and "Mayfair" not in str(spans)
    command(*history, "--snapshot", "invalid", fails=True)
    command(*history, "--at", "2100-01-01T00:00:00Z", fails=True)
    command(*history, "--at", "2022-02-30T00:00:00Z", fails=True)
    command(*history, "--at", "2022-02-20", fails=True)
    evidence = command("memory", "evidence", "--fact", hit["id"], "--revision", hit["revision"])
    assert any("Mayfair" in item["quote"] and len(item["revision"]) == 64 for item in evidence["items"])
    command("memory", "evidence", "--fact", hit["id"], "--revision", "stale", fails=True)
    command("memory", "retrieve", "--query", "Mayfair", "--budget", "250", fails=True)
    command("memory", "consolidate", "--subject", "Team", "--predicate", "uses", "--object", "Copper", fails=True)
    short = command("memory", "retrieve", "--query", "Mayfair", "--numbered", "true", "--bytes", "500")
    assert short["numbered"] and 0 < len(short["context"].encode()) <= 500
    reference = ("memory", "evidence", "--receipt", short["receipt"], "--position", "1")
    origin = command(*reference)
    assert origin["items"] == evidence["items"] and origin["fact"]["id"] == hit["id"]
    exact = origin["items"][0]["quote"]
    question = ("--question", "What does Mayfair depend on?", "--claim", exact)
    result = command(*reference, *question, "--quote", exact)["check"]
    assert result["state"] in ("blocked", "needsReview") and "quote" not in result["issues"], result
    bad = command(*reference, *question, "--quote", "UNKNOWN_VALUE")["check"]
    assert "quote" in bad["issues"] and bad["state"] == "blocked", bad
    command(*reference, *question, fails=True)
    command(*reference, *question, "--quote", exact, "--offset", "59", fails=True)
    command("memory", "evidence", "--fact", hit["id"], *question, "--quote", exact, fails=True)
    command(*reference, "--fact", hit["id"], fails=True)
    command("memory", "evidence", "--receipt", short["receipt"], fails=True)
    command("memory", "evidence", "--position", "1", fails=True)
    command("memory", "evidence", fails=True)
    command("memory", "retrieve", "--query", "Mayfair", "--bytes", "24001", fails=True)
    assert command("memory", "search", "--query", "Lavender")["items"] == []
    assert len(command("memory", "contradictions")["items"]) == 1
    assert command("memory", "timeline", "--limit", "1")["nextOffset"] == 1
    assert command("memory", "triples", "--fact", hit["id"])["subject"]
    assert command("memory", "expand", "--entity", a)["items"]
    assert command("memory", "similar", "--fact", hit["id"])["items"] == []
    candidate = ("memory", "similar", "--fact", hit["id"])
    command(*candidate, "--field", "passage", fails=True)
    command(*candidate, "--separate", "true", fails=True)
    command(*candidate, "--emphasis", "nearest", fails=True)
    command(*candidate, "--avoid", hit["id"], fails=True)
    command(*candidate, "--avoid", path[1]["id"], "--emphasis", "invented", fails=True)
    command(*candidate, "--avoid", path[1]["id"], "--field", "statement", fails=True)
    settings.update(allowProposals=True, revision=new())
    put("memoryPolicy", settings)
    for modern in [False, True]:
        for grant in [[], ["--propose"]]:
            with mcp("--preset", "memory", *grant) as pipe:
                if not modern:
                    pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                             "clientInfo": {"name": "memory", "version": "1"}}, modern=False)
                    pipe.send("notifications/initialized", modern=False, rpc_id=None)
                tools = pipe.ask("tools/list", modern=modern)["result"]["tools"]
                assert len(tools) == (18 if grant else 16)
                assert all(row["name"].startswith("daymark_memory_") for row in tools)

                def call(name, **fields):
                    return pipe.ask("tools/call", {"name": "daymark_memory_" + name, "arguments": fields}, modern=modern)

                def invoke(name, **fields):
                    raw = call(name, **fields)
                    assert not raw["result"]["isError"], raw
                    return raw["result"]["structuredContent"]

                # Changing a task tag should withdraw its linked note in
                # this same process. Ordinary Library access is independent.
                task = command("task", "add", "--title", "Check the glaze")
                linked = command("note", "add", "--task", task["id"], "--title", "Recipe",
                                 "--body", "Celadon uses Malachite.")
                visible = invoke("retrieve", query="Celadon", budget=500, limit=1)
                assert "Malachite" in visible["context"]
                command("task", "update", "--id", task["id"], "--tags", "＃비공개")
                withdrawn = invoke("changes", receipt=visible["receipt"])
                assert withdrawn["changes"] == [{"position": 1, "status": "unavailable"}], withdrawn
                assert "Malachite" not in str(withdrawn) and "Celadon" not in str(withdrawn)
                assert invoke("explain", receipt=visible["receipt"])["context"] == ""
                assert not invoke("search", query="Celadon")["items"]
                assert "Malachite" in command("note", "show", "--id", linked["id"])["body"]

                brief = invoke("session_start", query="Mayfair", budget=500)
                assert brief["count"] > 0 and 0 < brief["estimatedTokens"] <= 500
                session = brief["receipt"]
                assert call("similar", fact=hit["id"], avoid=path[1]["id"], emphasis="balanced")["result"]["isError"]
                assert call("similar", fact=hit["id"], separate=True)["result"]["isError"]
                observed = invoke("intervals", fact=hit["id"], start=history[5], end=history[7], suggestions=True, snapshot=stamp)
                assert observed["items"][0]["coverage"] == "gap"
                assert observed["included"] >= 1
                indexed = invoke("impact", fact=hit["id"])
                assert indexed["items"][0]["receipt"] == session
                assert indexed["items"][0]["positions"] == [1]
                assert indexed["items"][0]["changes"] == []
                assert "reviewed" not in str(indexed) and "Mayfair" not in str(indexed)
                resumed = invoke("session_start", query="Mayfair", budget=500, reuse=session)
                assert resumed["context"] == "" and resumed["estimatedTokens"] == 0
                assert resumed["reused"] == brief["count"] and resumed["fresh"] == 0
                assert assemble(brief, resumed)["context"] == brief["context"]
                assert call("retrieve", reuse=session, query="Mayfair")["result"]["isError"]
                assert call("session_start", reuse=new(), query="Mayfair")["result"]["isError"]
                assert call("session_start", reuse=session, project=new(), query="Mayfair")["result"]["isError"]
                why = invoke("explain", receipt=session)
                assert why["context"] == brief["context"] and why["signals"]
                assert "PRIVATE DIARY" not in str(why)
                fresh = invoke("changes", receipt=session)
                assert fresh["changes"] == [] and fresh["unchanged"] == brief["count"]
                assert fresh["context"] == "" and fresh["estimatedTokens"] == 0
                assert call("changes", receipt=session, budget=100)["result"]["isError"]
                assert call("changes", receipt=session, project=new())["result"]["isError"]
                marker = command("note", "add", "--title", "Studio", "--body", "Alhambra uses Marigold.")
                local = invoke("retrieve", query="Alhambra", budget=500, limit=1)
                short = invoke("retrieve", query="Alhambra", budget=500, numbered=True, bytes=500)
                assert short["numbered"] and 0 < len(short["context"].encode()) <= 500
                line = json.loads(short["context"].split("\n")[1])
                assert line["id"] == "1" and "location" not in line and line["source"] == "note"
                ref = invoke("evidence", receipt=short["receipt"], position=1)
                assert ref["position"] == 1 and "Marigold" in ref["items"][0]["quote"]
                assert ref["fact"]["id"] in local["context"] and ref["fact"]["id"] not in short["context"]
                trial = dict(receipt=short["receipt"], position=1, question="Alhambra는 무엇을 사용하나요?",
                             claim="Alhambra uses 87 Marigold.", quote=ref["items"][0]["quote"])
                checked = invoke("evidence", **trial)
                assert checked["check"]["state"] == "blocked" and "number" in checked["check"]["issues"], checked
                assert trial["claim"] not in str(checked) and trial["question"] not in str(checked)
                assert call("evidence", receipt=short["receipt"], position=1, claim="no")["result"]["isError"]
                compact = invoke("retrieve", query="Alhambra", numbered=True, bytes=500, reuse=short["receipt"])
                assert compact["reused"] == short["count"] and not compact["context"]
                assert assemble(short, compact)["context"] == short["context"]
                assert call("evidence", receipt=short["receipt"], position=0)["result"]["isError"]
                assert call("retrieve", query="Alhambra", bytes=0)["result"]["isError"]
                assert local["count"] == 1 and "Marigold" in local["context"]
                command("note", "update", "--id", marker["id"], "--body", "Hide this private replacement.")
                cut = invoke("retrieve", query="Alhambra", budget=500, reuse=local["receipt"])
                stale = call("evidence", receipt=short["receipt"], position=1)
                assert call("evidence", **trial)["result"]["isError"]
                assert stale["result"]["isError"] and "Marigold" not in str(stale) and "private replacement" not in str(stale)
                assert cut["dropped"] == [1] and cut["context"] == ""
                assert assemble(local, cut)["context"] == ""
                assert "Marigold" not in str(cut) and "private replacement" not in str(cut)
                changed = invoke("changes", receipt=local["receipt"])
                assert changed["changes"] == [{"position": 1, "status": "unavailable"}], changed
                assert changed["unavailable"] == 1 and changed["context"] == ""
                assert "Marigold" not in str(changed) and "private replacement" not in str(changed)
                assert len(invoke("path", start=a, end=b)["items"]) == 2
                assert invoke("path", start=b, end=a, forward=True)["state"] == "noMatch"
                assert invoke("path", start=a, end=b, trust="sourced")["state"] == "noMatch"
                assert invoke("path", start=b, end=a, trust="any")["items"][0]["reversed"]
                assert invoke("path", start=q, end=f, forward=True, alternate=True) == pair
                assert call("path", start=a, end=b, trust="unknown")["result"]["isError"]
                if grant:
                    fields = dict(session=session, subject="Editor", negative="Network timeout", prospective="Try offline")
                    for bad in [["negative=0"], ["missing=1"], ["negative=61"], ["semantic=1"],
                                ["negative=1", "negative=1"], ["negative=01"], [], ["negative=1=1"]]:
                        assert call("session_end", **fields, background=bad)["result"]["isError"]
                    fields["background"] = ["negative=1"]
                    result = invoke("session_end", **fields)
                    assert call("session_end", **dict(fields, background=["prospective=1"]))["result"]["isError"]
                    assert result["needsReview"] and len(result["proposals"]) == 2
                    assert invoke("session_end", **fields) == result
                    assert call("session_end", **dict(fields, prospective="New result"))["result"]["isError"]
                    proposal = invoke("consolidate", subject="Editor", predicate="uses", object="Quartz")
                    assert proposal["needsReview"]
                    assert all(row["trust"] == "proposal" for row in invoke("triples", filter="pending", category="negative")["items"])
                    assert "Quartz" not in invoke("session_start", query="Quartz")["context"]
                else:
                    assert call("session_end", session=session, subject="Editor", negative="No")["error"]["code"] == -32602
                    assert call("consolidate", subject="Editor", predicate="uses", object="Quartz")["error"]["code"] == -32602
                settings.update(allowTools=False, revision=new())
                put("memoryPolicy", settings)
                assert call("session_start", reuse=session, query="Mayfair")["result"]["isError"]
                assert call("stats")["result"]["isError"]
                assert call("intervals", fact=hit["id"], start=history[5], end=history[7])["result"]["isError"]
                assert call("impact", fact=hit["id"])["result"]["isError"]
                assert call("explain", receipt=session)["result"]["isError"]
                assert call("changes", receipt=session)["result"]["isError"]
                settings.update(allowTools=True, revision=new())
                put("memoryPolicy", settings)
    unique = command("memory", "retrieve", "--query", "Mayfair", "--limit", "1")
    base = command("memory", "retrieve", "--query", "Mayfair", "--reuse", unique["receipt"], "--limit", "1")
    assert assemble(unique, base)["context"] == unique["context"]
    for error in [dict(contextSHA256="bad"), dict(previous=new()), dict(order=[2]),
                  dict(order=[True]), dict(dropped=[1]), dict(reused=0)]:
        try:
            assemble(unique, dict(base, **error))
        except ValueError:
            continue
        raise AssertionError("Invalid continuation accepted")
    command("memory", "retrieve", "--query", "Mayfair", "--reuse", "bad", fails=True)
    command("memory", "search", "--query", "Mayfair", "--reuse", unique["receipt"], fails=True)
    unchanged = command("memory", "changes", "--receipt", unique["receipt"])
    assert unchanged["count"] == 1 and unchanged["unchanged"] == 1 and not unchanged["changes"]
    command("memory", "changes", "--receipt", unique["receipt"], "--budget", "250", fails=True)
    older = command("memory", "session_start", "--query", "Mayfair", "--limit", "1")["receipt"]
    newer = command("memory", "session_start", "--query", "Mayfair", "--limit", "1")["receipt"]
    assert command("memory", "impact", "--fact", hit["id"], "--limit", "1")["next"] == newer
    command("memory", "impact", "--after", unique["receipt"], fails=True)
    command("memory", "impact", "--limit", "33", fails=True)
    dispute = command("note", "add", "--title", "Dispute", "--body", "Mayfair does not depend on Turquoise.")
    replacement = command("memory", "retrieve", "--query", "Mayfair", "--reuse", unique["receipt"])
    assert replacement["dropped"] == [1] and replacement["fresh"] >= 1
    assert assemble(unique, replacement)["context"] == command("memory", "retrieve", "--query", "Mayfair")["context"]
    affected = command("memory", "impact", "--fact", hit["id"], "--after", newer)
    assert affected["items"][0]["receipt"] == older and len(affected["items"]) == 1, affected
    assert affected["items"][0]["changes"] == [dict(position=1, status="newConflict", conflicting=True)]
    assert "Turquoise" not in str(affected)
    issue = command("memory", "changes", "--receipt", unique["receipt"])
    assert issue["changes"][0]["status"] == "newConflict" and issue["updated"] == 1, issue
    assert issue["changes"][0]["conflict"] and issue["changes"][0]["included"]
    assert 0 < issue["estimatedTokens"] <= 500
    assert json.loads(issue["context"].splitlines()[1])["conflict"]
    command("note", "update", "--id", first["id"], "--body", "Tailor uses Copper.")
    command("memory", "evidence", "--fact", hit["id"], fails=True)
    command(*history, fails=True)
    command("memory", "impact", "--fact", hit["id"], fails=True)
    unseen = command("memory", "impact")
    assert len(unseen["items"]) == 2 and unseen["items"][0]["changes"][0]["status"] == "unavailable"
    assert hit["id"] not in str(unseen) and "Mayfair" not in str(unseen)
    removed = command("memory", "changes", "--receipt", unique["receipt"])
    assert removed["changes"] == [{"position": 1, "status": "unavailable"}], removed
    assert "Tailor" not in str(removed) and "Turquoise" not in str(removed)
    assert hit["id"] not in str(removed)
    command("note", "update", "--id", dispute["id"], "--body", "Resolved.")
    assert not command("memory", "expand", "--entity", a)["items"]
    put("preferences", {"id": new(), "disabled": ["memory"]})
    command("memory", "stats", fails=True)
    print("Memory claims, typed paths, receipts, worker sessions and revocation passed on CLI and both MCP versions.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-memory-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        check()
