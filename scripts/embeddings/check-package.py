#!/usr/bin/env python3
"""Verify a trusted arm64 Daymark.app with its optional Qwen3 helper.

Works offline on a Mac with sandbox-exec and the exact, separately supplied
Q8_0 file. The optional index test copies it into a disposable home.
Every subprocess runs with restricted writes and denied network access.
"""
import argparse
import hashlib
import json
import math
import shutil
from pathlib import Path
import platform
import select
import stat
import struct
import subprocess
import tempfile

DIGEST = "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439"
MODEL = "Qwen3-Embedding-0.6B-Q8_0.gguf"
PROFILE = """(version 1)
(allow default)
(deny network*)
(deny file-write*)
(allow file-write* (subpath (param "ROOT")) (literal "/dev/null"))
"""
QUERY = "Instruct: Find a relevant personal workspace passage that answers the question.\nQuery:"
PASSAGES = [
    "The observatory chose a dark meadow away from city lights to watch shooting stars.",
    "The bakery moved the sourdough beside the stove to improve fermentation.",
    "기차역에 도착한 승객은 승강장 옆 보관함에 여행 가방을 맡겼다.",
    "목재 의자를 고치려면 헐거운 나사를 조여야 한다.",
]
QUESTIONS = [
    "도시의 불빛을 피해 유성우를 관찰할 장소는 어디인가요?",
    "빵 반죽이 잘 부풀도록 따뜻하게 해 준 방법은 무엇인가요?",
    "Where can I leave luggage at the train station?",
    "How do I repair a wobbly wooden chair?",
]


def check(ok, message):
    if not ok:
        raise SystemExit(message)


def digest(file):
    result = hashlib.sha256()
    with file.open("rb") as source:
        for block in iter(lambda: source.read(1 << 20), b""):
            result.update(block)
    return result.hexdigest()


def frame(entries):
    packet = bytearray(struct.pack("<I", len(entries)))
    for entry in entries:
        data = entry.encode("utf-8")
        packet.extend(struct.pack("<I", len(data)))
        packet.extend(data)
    return packet


def dot(a, b):
    return math.fsum(x*y for x, y in zip(a, b))


def protocol(run, helper, weights):
    questions = [QUERY + text for text in QUESTIONS]
    # Infer a reversed batch after a second request to check ordering and reset.
    batches = [PASSAGES, questions, list(reversed(PASSAGES))]
    answer = run([helper, weights], b"".join(map(frame, batches)))
    check(answer[:4] == b"DMV1", "Missing DMV1 handshake.")
    offset = 4
    received = []
    for batch in batches:
        check(answer[offset:offset+4] == struct.pack("<I", len(batch)), "Wrong output count.")
        offset += 4
        vectors = []
        for _ in batch:
            check(len(answer) - offset >= 4096, "Missing vector data.")
            row = struct.unpack_from("<1024f", answer, offset)
            offset += 4096
            length = math.sqrt(dot(row, row))
            check(math.isfinite(length) and length > 0, "Empty or invalid vector.")
            vectors.append(tuple(item / length for item in row))
        received.append(vectors)
    check(offset == len(answer), "Unexpected bytes after the last vector.")
    notes, queries, repeated = received
    same = [dot(x, y) for x, y in zip(notes, reversed(repeated))]
    check(min(same) >= 0.999, "Repeated inputs drifted or changed order.")
    scores = [[dot(query, item) for item in notes] for query in queries]
    hits = [row.index(max(row)) for row in scores]
    margins = [row[i] - max(row[:i] + row[i+1:]) for i, row in enumerate(scores)]
    check(hits == list(range(len(notes))) and min(margins) > 0,
          f"Unexpected first choices (zero-based) {hits}")
    print(f"DMV1   {len(batches)} batches   {sum(map(len, batches))} vectors   1024 finite floats each")
    print(f"Cross-language retrieval   4/4 first   minimum cosine margin {min(margins):.4f}")
    print(f"Reversed order   4/4 repeated   minimum cosine {min(same):.6f}")


def verify_sources(pipe, ids, scratch_model):
    """Keep a single MCP server open to reuse a warm model across queries."""
    request_id = 0

    def ask(method, params, notify=False):
        nonlocal request_id
        request = dict(jsonrpc="2.0", method=method, params=params)
        if not notify:
            request_id += 1
            request["id"] = request_id
        pipe.stdin.write(json.dumps(request).encode("ascii") + b"\n")
        pipe.stdin.flush()
        if notify:
            return
        check(select.select([pipe.stdout], [], [], 200)[0], "The packaged server timed out.")
        row = pipe.stdout.readline()
        check(row, "Unexpected EOF from the MCP server.")
        answer = json.loads(row)
        check(answer.get("id") == request_id and "result" in answer, f"Unexpected reply for {method}.")
        return answer["result"]

    protocol = "2025-11-25"
    handshake = ask("initialize", dict(protocolVersion=protocol, capabilities={},
                                       clientInfo=dict(name="packaged-test", version="1")))
    check(handshake["protocolVersion"] == protocol, "Protocol mismatch.")
    ask("notifications/initialized", {}, notify=True)

    def read(action, **args):
        result = ask("tools/call", dict(name="daymark_memory_" + action, arguments=args))
        check(not result.get("isError"), f"Memory {action} failed.")
        return result["structuredContent"]

    for i, question in enumerate(QUESTIONS):
        result = read("search", query=question, budget=500, limit=1)
        check(result.get("embeddingModel") == "Qwen3 on this Mac" and "textFallback" not in result,
              f"Question {i+1} did not use the local model. {result.get('textFallback', '')}")
        check(result["count"] == len(result["items"]) == 1, "Expected one claim.")
        fact = result["items"][0]
        source = read("evidence", fact=fact["id"], revision=fact["revision"])
        check(not fact["conflict"] and fact["current"] and any(
            row["source"]["id"] == ids[i] and row["quote"] and row["quote"] in PASSAGES[i]
            for row in source["items"]), f"Question {i+1} returned the wrong source.")
    print("Packaged daymarkctl MCP   4/4 semantic lookups   4/4 first citations match synthetic notes", flush=True)
    # Hide only the fixture copy while this client still has a warm worker.
    scratch_model.rename(scratch_model.with_suffix(".withdrawn"))
    degraded = read("search", query=QUESTIONS[0], budget=500, limit=1)
    check("embeddingModel" not in degraded and degraded.get("textFallback"),
          "The packaged process did not report a missing model.")
    print("Same client   text fallback reported when the temporary model became unavailable")


def check_cli(run, prefix, env, root, app, weights, core):
    """Generate synthetic vectors in a disposable database, then use only
    the real packaged daymarkctl for retrieval and source verification."""
    contents = root / "Study.app/Contents"
    bin_dir = contents / "MacOS"
    bin_dir.mkdir(parents=True)
    for folder in ("Frameworks", "Helpers"):
        shutil.copytree(app / "Contents" / folder, contents / folder, symlinks=True)

    objects = sorted((core / "DaymarkCore.build").glob("*.swift.o"))
    check(objects and (core / "Modules/DaymarkCore.swiftmodule").is_file(),
          "Pass a built arm64 DaymarkCore directory from the same checkout as the app.")
    fixture = bin_dir / "fixture"
    program = Path(__file__).resolve().with_name("PackageFixture.swift")
    print("Preparing a temporary desktop index with matching DaymarkCore objects…", flush=True)
    run(["/usr/bin/swiftc", "-parse-as-library", "-module-cache-path", root / "cache",
         "-I", core / "Modules", *objects, program, "-lsqlite3", "-o", fixture])

    folder = root / "home/Library/Application Support/Daymark/Models"
    folder.mkdir(parents=True, mode=0o700)
    check(folder.resolve() == folder, "Temporary model folder must be local and private.")
    run(["/bin/cp", "-cn", weights, folder / MODEL])
    check((folder / MODEL).is_file() and not (folder / MODEL).is_symlink(), "Missing model copy.")
    samples = dict(passages=PASSAGES, queries=QUESTIONS)
    ids = json.loads(run([fixture], json.dumps(samples).encode("ascii")))
    print("Live Meaning search   4/4 expected notes first   no receipts or workspace writes", flush=True)
    check(len(ids) == len(PASSAGES) and (root / "test.sqlite").is_file(), "Fixture did not initialize.")
    check((folder / ".qwen-0.lock").is_file(), "Missing local lease file.")

    print("Testing the two read-only Memory tools through the packaged server…", flush=True)
    cli = app / "Contents/MacOS/daymarkctl"
    commands = "daymark_memory_search,daymark_memory_evidence"
    with subprocess.Popen([*prefix, cli, "mcp", "--preset", "memory", "--tools", commands],
                          cwd=root, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL) as pipe:
        try:
            verify_sources(pipe, ids, folder / MODEL)
            pipe.stdin.close()
            check(pipe.wait(timeout=20) == 0, "The packaged server failed at exit.")
        finally:
            if pipe.poll() is None:
                pipe.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Trusted .app with the optional Apple silicon helper")
    parser.add_argument("weights", type=Path, help="Verified local Q8_0 file")
    parser.add_argument("--core", type=Path, help="Also check packaged CLI with matching built DaymarkCore directory")
    args = parser.parse_args()
    check((platform.system(), platform.machine()) == ("Darwin", "arm64"), "Use an Apple silicon Mac.")
    helper = args.app.resolve() / "Contents/Helpers/DaymarkVector"
    check(helper.is_file() and not helper.is_symlink(), "Missing packaged helper.")
    check(args.weights.is_file() and not args.weights.is_symlink(), "Supply a regular local model file.")
    weights = args.weights.resolve()
    check(stat.S_ISREG(weights.stat().st_mode) and weights.stat().st_size == 639150592 and
          digest(weights) == DIGEST, "Unexpected model size or SHA-256.")
    with tempfile.TemporaryDirectory(prefix="daymark-qwen-") as temporary:
        root = Path(temporary).resolve()
        home = root / "home"
        cache = root / "tmp"
        home.mkdir(mode=0o700)
        cache.mkdir(mode=0o700)
        env = dict(HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(cache),
                   PATH="/usr/bin:/bin", DAYMARK_DATABASE=str(root / "test.sqlite"))

        prefix = ["/usr/bin/sandbox-exec", "-D", f"ROOT={root}", "-p", PROFILE]

        def run(command, data=b""):
            proc = subprocess.run([*prefix, *command],
                                  input=data, cwd=root, env=env, capture_output=True, timeout=180)
            if proc.returncode != 0:
                detail = proc.stderr[:250].decode("utf-8", errors="replace").strip()
                raise SystemExit(f"{Path(command[0]).name} returned {proc.returncode}. {detail}")
            return proc.stdout

        run(["/usr/bin/codesign", "--verify", "--strict", "--deep", args.app.resolve()])
        run(["/usr/bin/codesign", "--verify", "--strict", helper])
        protocol(run, helper, weights)
        if args.core:
            check_cli(run, prefix, env, root, args.app.resolve(), weights, args.core.resolve())
    print("Temporary home removed.")


if __name__ == "__main__":
    main()
