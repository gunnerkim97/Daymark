"""Measure the same synthetic reads through direct and compact MCP catalogs."""
import contextlib
import json
import os
from pathlib import Path
import sys
import tempfile
import uuid

if __name__ == "__main__" and (len(sys.argv) != 4 or not __debug__):
    raise SystemExit("Run scripts/memory/token-counts.sh --compact with assertions enabled")

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Tests" / "CLI"))
from token_counts import counter
from integration import LEGACY, MODERN, command, mcp
from mcp_presets import handshake
from memory import new, put


# Deliberate misses keep result size constant across machines and runs.
SCENARIOS = {
    "planner": ("daymark_task_list", {"status": "ready"}, "task"),
    "research": ("daymark_note_list", {"query": "종이"}, "note"),
    "monitor": ("daymark_worker_list", {"active": True}, "worker"),
    "memory": ("daymark_memory_entity", {"name": "Indigo"}, "entity"),
}


def setup(folder):
    os.environ.update(HOME=folder, CFFIXED_USER_HOME=folder, TMPDIR=folder,
                      DAYMARK_DATABASE=str(Path(folder) / "workspace.sqlite"), DAYMARK_OFFLINE="1")
    command("memory", "stats", fails=True)
    service = dict(endpoint="http://127.0.0.1:8765/v1", model="fixture", revision="v1",
                   dimension=384, template="e5", pooling="mean")
    policy = dict(id="00000000-0000-4000-8000-000000000029", enabled=True, providers=["library"],
                  exclusions=[], approved=[], allowTools=True, allowProposals=False, autoBrief=False,
                  offerConsolidation=False, budget=2000, revision=new(), indexOnLoopback=False,
                  embedding=dict(provider="off", service=service))
    put("memoryPolicy", policy)


def definition(row):
    return {key: row[key] for key in ("name", "description", "inputSchema")}


@contextlib.contextmanager
def session(count, modern, *flags):
    def tokens(value):
        return count(json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False))

    with mcp(*flags) as pipe:
        instructions = handshake(pipe, modern)["instructions"]
        tools = pipe.ask("tools/list", modern=modern)["result"]["tools"]
        fields = {row["name"]: definition(row) for row in tools}
        catalog = dict(tools=len(tools), tokens=tokens(tools), definitions=tokens(list(fields.values())),
                       instructions=count(instructions))

        def call(name, arguments):
            request = dict(name=name, arguments=arguments)
            reply = pipe.ask("tools/call", request, modern=modern)["result"]
            assert not reply["isError"], reply
            result = reply["structuredContent"]
            assert result == json.loads(reply["content"][0]["text"])
            sent, received = tokens(request), tokens(result)
            return result, dict(request=sent, result=received, tokens=sent + received)

        yield fields, catalog, call


def discover(call, target, fields, keyword=None):
    args = {"query": keyword} if keyword else {}
    spent = pages = 0
    while True:
        page, cost = call("daymark_find", args)
        spent += cost["tokens"]
        pages += 1
        assert 0 < len(page["matches"]) <= 8
        for hit in page["matches"]:
            assert hit["description"] == fields[hit["name"]]["description"]
            if hit["name"] == target:
                if "inputSchema" not in hit:
                    result, cost = call("daymark_find", {"query": target})
                    spent += cost["tokens"]
                    pages += 1
                    hit, = result["matches"]
                assert hit == fields[target]
                return dict(tokens=spent, calls=pages)
        assert args.get("offset", 0) < page["nextOffset"] < len(fields)
        args["offset"] = page["nextOffset"]


def measure(count, modern, reference, preset, name, arguments, keyword):
    flags = ["--preset", preset]
    with session(count, modern, *flags) as (fields, direct, call):
        expected, read = call(name, arguments)
        assert reference == (expected, read) and expected["items"] == []
    with session(count, modern, "--tools", name) as (only, single, call):
        assert only == {name: fields[name]}
        assert call(name, arguments) == (expected, read)
    with session(count, modern, *flags, "--compact") as (wrappers, compact, call):
        assert set(wrappers) == {"daymark_find", "daymark_read"}
        exact = {}
        for operation in fields:
            result, exact[operation] = call("daymark_find", {"query": operation})
            assert result["matches"] == [fields[operation]]
        search = discover(call, name, fields, keyword)
        browse = discover(call, name, fields)
        result, wrapped = call("daymark_read", dict(name=name, arguments=arguments))
        assert result == expected

    # One listing per session. Compose repeated identical reads from measured costs.
    lookup = exact[name]["tokens"]
    one = dict(direct=direct["tokens"] + read["tokens"], single=single["tokens"] + read["tokens"])
    base = compact["tokens"] + wrapped["tokens"]
    one.update(exact=base + lookup, keyword=base + search["tokens"], browse=base + browse["tokens"])
    ten = dict(direct=direct["tokens"] + 10 * read["tokens"],
               exactOnce=compact["tokens"] + lookup + 10 * wrapped["tokens"],
               exactEachTime=compact["tokens"] + 10 * (lookup + wrapped["tokens"]))
    return dict(preset=preset, name=name, direct=direct, single=single, compact=compact,
                directRead=read, wrappedRead=wrapped, exactLookup=exact[name], keywordLookup=search,
                browseLookup=browse, fetchEverySchema=compact["tokens"] + sum(t["tokens"] for t in exact.values()),
                one=one, ten=ten,
                roundTrips=dict(direct=2, single=2, exact=3, keyword=2 + search["calls"],
                                browse=2 + browse["calls"], tenDirect=11, tenExactOnce=12,
                                tenExactEachTime=21))


def project_pair(count, modern):
    project = "A11BC23C-4E5F-4123-8056-123456789ABC"
    put("project", dict(id=project, name="Ink lab", archived=False, details="", tint="blue",
                        createdAt="2026-01-01T00:00:00Z"))
    for i in range(20):
        title = f"Check panel {i+1}" if i % 2 else f"{i+1}번 패널 확인"
        put("task", dict(id=str(uuid.uuid5(uuid.UUID(project), title)).upper(), title=title,
                         projectID=project, notes="", priority=0, duration=25, repetition="never",
                         tags=[], steps=[], createdAt=f"2026-01-01T00:{i:02d}:00Z"))

    def run(*flags):
        with session(count, modern, *flags) as (_, catalog, call):
            costs = dict(catalog=catalog["tokens"], lookup=0, requests=0, results=0)

            def read(name, arguments):
                if "--compact" in flags:
                    hits, lookup = call("daymark_find", {"query": name})
                    assert hits["matches"][0]["inputSchema"]
                    costs["lookup"] += lookup["tokens"]
                    result, cost = call("daymark_read", dict(name=name, arguments=arguments))
                else:
                    result, cost = call(name, arguments)
                costs["requests"] += cost["request"]
                costs["results"] += cost["result"]
                return result

            projects = read("daymark_project_list", {})
            tasks = read("daymark_task_list", dict(project=projects["items"][0]["id"], status="ready"))
            assert len(projects["items"]) == 1 and len(tasks["items"]) == 20
            costs["total"] = sum(costs.values())
            costs["instructions"] = catalog["instructions"]
            costs["roundTrips"] = 5 if "--compact" in flags else 3
            return (projects, tasks), costs

    direct, preset = run("--preset", "planner")
    wrapping, compact = run("--preset", "planner", "--compact")
    pinned, selected = run("--tools", "daymark_project_list,daymark_task_list")
    assert direct == wrapping == pinned
    return dict(direct=preset, compact=compact, selected=selected)


def study(count, modern):
    with tempfile.TemporaryDirectory(prefix="daymark-compact-") as folder:
        setup(folder)
        with session(count, modern) as (_, complete, call):
            reference = {key: call(name, args) for key, (name, args, _) in SCENARIOS.items()}
        results = [measure(count, modern, reference[key], key, *case) for key, case in SCENARIOS.items()]
        for row in results:
            row["one"]["default"] = complete["tokens"] + row["directRead"]["tokens"]
        return dict(defaultCatalog=complete, results=results, projectPair=project_pair(count, modern))


if __name__ == "__main__":
    with counter(sys.argv[2], sys.argv[3]) as count:
        legacy = study(count, False)
        modern = study(count, True)
        assert modern == legacy
        print(json.dumps(dict(protocols=[LEGACY, MODERN], **modern), indent=2))
