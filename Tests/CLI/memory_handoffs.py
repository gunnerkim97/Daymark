"""A 100-session synthetic cache study for the CLI and both MCP transports.

Use python3 -B Tests/CLI/memory_handoffs.py /path/to/daymarkctl
All records, client caches and MCP servers are temporary. No provider is used.
"""
import contextlib
import json
import os
import statistics
import tempfile
from pathlib import Path

from integration import LEGACY, MODERN, command, mcp
from memory import new, put, assemble


@contextlib.contextmanager
def client(protocol):
    if protocol == "CLI":
        def cli(expired=False, **fields):
            if expired:
                message = command("memory", "session_start", "--json", "-", stdin=fields, fails=True)
                assert "receipt is unavailable" in message
                return
            return command("memory", "session_start", "--json", "-", stdin=fields)
        yield cli
        return
    with mcp("--preset", "memory") as pipe:
        if protocol == LEGACY:
            pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                    "clientInfo": {"name": "review", "version": "1"}}, modern=False)
            pipe.send("notifications/initialized", modern=False, rpc_id=None)

        def request(expired=False, **fields):
            raw = pipe.ask("tools/call", {"name": "daymark_memory_session_start", "arguments": fields},
                           modern=protocol == MODERN)
            if expired:
                assert raw["result"]["isError"] and "receipt is unavailable" in str(raw), raw
                return
            assert not raw["result"]["isError"], raw
            return raw["result"]["structuredContent"]
        yield request


def size(reply):
    return len(json.dumps(reply, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))


def study(protocol, observe=None):
    command("memory", "stats", fails=True)
    policy = dict(id="00000000-0000-4000-8000-000000000029", enabled=True,
                  providers=["library", "diary"], exclusions=[], approved=[], allowTools=True,
                  allowProposals=False, autoBrief=False, offerConsolidation=False, budget=2000, revision=new(),
                  indexOnLoopback=False, embedding=dict(provider="off", service=dict(
                      endpoint="http://127.0.0.1:8765/v1", model="fixture", revision="v1",
                      dimension=384, template="e5", pooling="mean")))
    put("memoryPolicy", policy)
    put("diaryEntry", dict(id=new(), dayKey="2026-12-14", title="Day notes", text="Mural requires PrivateDye.", links=[]))
    titles = ["Indigo", "Bamboo", "Linen", "Vellum", "Walnut", "Brass", "Cobalt", "Charcoal", "Cedar", "Pine"]

    def add(text):
        return command("note", "add", "--title", "Supply plan", "--body", text)

    notes = [add(f"Mural panel {i} requires {name}.") for i, name in enumerate(titles)]
    hidden = add("Mural requires RestrictedPaper.")
    policy.update(exclusions=[dict(kind="note", id=hidden["id"])], revision=new())
    put("memoryPolicy", policy)
    before = None
    counts = dict(matched=0, expired=0, unchanged=0, fresh=0, reused=0, dropped=0, directBytes=0, incrementalBytes=0,
                  fullEstimatedTokens=0, incrementalEstimatedTokens=0)
    sizes = []
    with client(protocol) as run:
        for i in range(1, 101):
            if i % 4 == 0:
                panel = i // 4 % len(notes)
                command("note", "update", "--id", notes[panel]["id"], "--body",
                        f"Mural panel {panel} requires {titles[panel]} finish number {i // 4}.")
            if i % 10 == 3:
                add(f"Mural visit {i} requires ticket number {100 + i}.")
            if i in (31, 64):
                policy.update(exclusions=policy["exclusions"] + [dict(kind="note", id=notes[i // 20]["id"])],
                              revision=new())
                put("memoryPolicy", policy)
            topic = "Mural" if i % 7 else "Mural visit"
            request = dict(query=topic, budget=500 if i % 9 == 0 else 2000)
            direct = run(**request)
            assert direct["count"] > 0
            if i in (31, 64):
                run(**request, reuse=before["receipt"], expired=True)
                before = None
                counts["expired"] += 1
            if before is None:
                delta = current = direct
                counts["fresh"] += direct["count"]
            else:
                delta = run(**request, reuse=before["receipt"])
                current = assemble(before, delta)
                assert current["context"] == direct["context"]
                counts["matched"] += 1
                counts["unchanged"] += int(delta["context"] == "")
                for key in ("fresh", "reused"):
                    counts[key] += delta[key]
                counts["dropped"] += len(delta["dropped"])
            for denied in ("RestrictedPaper", "PrivateDye"):
                assert denied not in str(current) and denied not in str(delta)
            if i >= 31:
                assert "Bamboo" not in current["context"]
            if i >= 64:
                assert "Vellum" not in current["context"]
            if observe is not None:
                observe(request, direct, delta, run)
            before = current
            counts["directBytes"] += size(direct)
            counts["incrementalBytes"] += size(delta)
            counts["fullEstimatedTokens"] += direct["estimatedTokens"]
            counts["incrementalEstimatedTokens"] += delta["estimatedTokens"]
            sizes.append(delta["estimatedTokens"])
    assert counts["matched"] == 97 and counts["expired"] == 2 and 0 < counts["reused"] and 0 < counts["dropped"]
    print(json.dumps(dict(protocol=protocol, sessions=100, medianAdded=statistics.median(sizes), **counts)), flush=True)


if __name__ == "__main__":
    for name in ("CLI", LEGACY, MODERN):
        with tempfile.TemporaryDirectory(prefix="daymark-sessions-") as folder:
            os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "case.sqlite")
            study(name)
