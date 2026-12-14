#!/usr/bin/env python3
"""Repeat the paired-question study with and without local Qwen3 on Apple silicon.

Use a trusted installed or built app, matching DaymarkCore objects and the
pinned GGUF. The test makes both arms from a single synthetic SQLite seed.
There is no download. All subprocesses deny network and non-temporary writes.
"""
import argparse
from contextlib import closing, contextmanager
from copy import deepcopy
from hashlib import sha256
import json
from pathlib import Path
import platform
import select
import shutil
import sqlite3
from statistics import median
import subprocess
import tempfile

from abstention import Workspace, check, emit, fixture, score


MODEL = "Qwen3-Embedding-0.6B-Q8_0.gguf"
DIGEST = "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439"
PROFILE = """(version 1)
(allow default)
(deny network*)
(deny file-write*)
(allow file-write* (subpath (param "ROOT")) (literal "/dev/null"))
"""
LEGACY = "2025-11-25"
MODERN = "2026-07-28"


def digest(path):
    value = sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1 << 20), b""):
            value.update(chunk)
    return value.hexdigest()


class Theatre(Workspace):
    """Keep one read-only stdio client open so queries can reuse the worker."""

    def request(self, method, params, notify=False):
        if self.version == MODERN:
            params["_meta"] = {"io.modelcontextprotocol/protocolVersion": self.version,
                               "io.modelcontextprotocol/clientCapabilities": {}}
        message = dict(method=method, params=params, jsonrpc="2.0")
        if not notify:
            self.number += 1
            message["id"] = self.number
        self.pipe.stdin.write(json.dumps(message).encode("ascii") + b"\n")
        self.pipe.stdin.flush()
        if notify:
            return
        check(select.select([self.pipe.stdout], [], [], 200)[0], "Memory request timed out.")
        line = self.pipe.stdout.readline()
        check(line, "Unexpected end of MCP stream.")
        output = json.loads(line)
        check(output.get("id") == self.number and "result" in output,
              f"Invalid MCP result for {method}")
        return output["result"]

    def invoke(self, group, action, deny, inputs):
        if group != "memory":
            return super().invoke(group, action, deny, inputs)
        response = self.request("tools/call", dict(name="daymark_memory_" + action, arguments=inputs))
        wire = json.dumps(response, ensure_ascii=False).casefold()
        check(all(term.casefold() not in wire for term in self.excluded),
              f"Out-of-scope content on the wire for {action}")
        content = response["content"][0]["text"]
        if deny:
            check(response.get("isError") and deny in content, f"Expected refusal for {action}")
            return dict(error=content)
        check(not response.get("isError"), f"Memory {action} failed. {content[:150]}")
        return response["structuredContent"]

    def query(self, mode, question):
        receipt, rows, context = super().query(mode, question)
        review = self.call("memory", "explain", receipt=receipt, project=self.project)
        signals = review["signals"]
        check(not review["changed"] and sha256(review["context"].encode()).hexdigest() == context
              and [s["id"] for s in signals] == [row["fact"] for row in rows],
              "Receipt no longer describes the same lines.")
        positive = sum(s["signals"]["semantic"] > 0 for s in signals)
        check(not positive or self.embedding, "Unexpected semantic hits with embeddings disabled.")
        self.timings.append(review["elapsedMs"])
        self.semantic.append(positive)
        return receipt, rows, context

    @contextmanager
    def tools(self, root, version):
        self.number = 0
        self.version = version
        self.timings, self.semantic = [], []
        with subprocess.Popen([*self.command, "mcp", "--preset", "memory"],
                              cwd=root, env=self.env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL) as self.pipe:
            try:
                if version == LEGACY:
                    response = self.request("initialize", dict(protocolVersion=version, capabilities={},
                                                                clientInfo=dict(name="theatre", version="1")))
                    check(response["protocolVersion"] == version, "Protocol mismatch.")
                    self.request("notifications/initialized", {}, notify=True)
                yield
                self.pipe.stdin.close()
                check(self.pipe.wait(timeout=20) == 0, "MCP failed on exit.")
            finally:
                if self.pipe.poll() is None:
                    self.pipe.kill()


def check_disputes(study, pairs):
    """After scoring, inspect both sides of the disputes independently of rank."""
    expected = {frozenset(study.ids[text] for text in pair["support"])
                for pair in pairs if pair["type"] == "dispute"}
    scope = dict(project=study.project)
    conflicts = study.call("memory", "contradictions", **scope, limit=12)
    resolved = set()
    for conflict in conflicts["items"]:
        sides = conflict["first"], conflict["second"]
        ids = frozenset(f["source"].split("/")[-1] for f in sides)
        if ids not in expected:
            continue
        check(len(ids) == 2 and sides[0]["negated"] != sides[1]["negated"], "Missing opposing claim.")
        for fact in sides:
            check(fact["project"] == study.project and fact["current"], "Unexpected claim scope.")
            reply = study.call("memory", "evidence", **scope, fact=fact["id"], revision=fact["revision"])
            check(len(reply["items"]) == 1, "Expected one quotation per disputed claim.")
            item = reply["items"][0]
            key = item["source"]["id"]
            check(fact["source"] == "note/" + key and item["revision"] == study.digests[key]
                  and item["location"] == "body line 1" and item["quote"] == study.sources[key][2]["body line 1"],
                  "Wrong source for a disputed claim.")
        resolved.add(ids)
    check(expected == resolved, "Missing pair of conflicting reports.")
    emit(conflictPairs=len(resolved), verifiedConflictQuotes=2 * len(resolved))


def prepare(root, run, app, weights, core):
    helper = app / "Contents/Helpers/DaymarkVector"
    check(helper.is_file() and not helper.is_symlink(), "Missing DaymarkVector helper.")
    run(["/usr/bin/codesign", "--verify", "--strict", "--deep", app])
    run(["/usr/bin/codesign", "--verify", "--strict", helper])
    check(weights.is_file() and not weights.is_symlink() and weights.stat().st_size == 639150592
          and digest(weights) == DIGEST, "Use the verified Qwen3 0.6B Q8_0 GGUF.")
    folder = root / "home/Library/Application Support/Daymark/Models"
    folder.mkdir(parents=True, mode=0o700)
    run(["/bin/cp", "-cn", weights, folder / MODEL])
    check((folder / MODEL).is_file() and not (folder / MODEL).is_symlink(), "Missing local model copy.")

    contents = root / "Theatre.app/Contents"
    binary = contents / "MacOS/index"
    binary.parent.mkdir(parents=True)
    for name in ("Frameworks", "Helpers"):
        shutil.copytree(app / "Contents" / name, contents / name, symlinks=True)
    objects = sorted((core / "DaymarkCore.build").glob("*.swift.o"))
    check(objects and (core / "Modules/DaymarkCore.swiftmodule").is_file(),
          "Pass matching built arm64 DaymarkCore objects.")
    source = Path(__file__).resolve().with_name("AbstentionIndex.swift")
    run(["/usr/bin/swiftc", "-parse-as-library", "-module-cache-path", root / "cache",
         "-I", core / "Modules", *objects, source, "-lsqlite3", "-o", binary])
    return binary


def compare(root, app, weights, core, version, reverse, retry, radio=False, translated=False):
    pairs = fixture(radio)
    prefix = ["/usr/bin/sandbox-exec", "-D", f"ROOT={root}", "-p", PROFILE]
    home = root / "home"
    home.mkdir(mode=0o700)
    temporary_env = dict(HOME=str(home), CFFIXED_USER_HOME=str(home), TMPDIR=str(home),
                         PATH="/usr/bin:/bin", DAYMARK_DATABASE=str(home / "unused.sqlite"))

    def run(command, env=None):
        proc = subprocess.run([*prefix, *command], input=b"", cwd=root,
                              env=env or temporary_env, capture_output=True, timeout=360)
        check(proc.returncode == 0, f"{Path(command[0]).name} failed. "
              f"{proc.stderr[:500].decode('utf-8', errors='replace')}")
        return proc.stdout

    indexer = prepare(root, run, app, weights, core)
    seed = Theatre(app / "Contents/MacOS/daymarkctl", home, prefix)
    seed.add_notes(pairs)
    source_digest = None
    for backend in ("text", "qwen"):
        study = deepcopy(seed)
        study.database = root / f"{backend}.sqlite"
        study.env["DAYMARK_DATABASE"] = str(study.database)
        with closing(sqlite3.connect(seed.database)) as source, closing(sqlite3.connect(study.database)) as target:
            source.backup(target)
        if backend == "qwen":
            study.embedding = "Qwen3 on this Mac"
        study.authorize()
        records = {key: study.digests[key] for key in (*study.sources, *study.ids.values(), study.other, study.away)}
        digest_value = sha256(json.dumps(records, sort_keys=True).encode()).hexdigest()
        check(source_digest is None or source_digest == digest_value, "Mismatched source revisions.")
        source_digest = digest_value
        emit(backend=backend, protocol=version, seedSHA256=source_digest)
        if backend == "qwen":
            emit(indexed=json.loads(run([indexer], study.env)), sha256=DIGEST)
            check((home / "Library/Application Support/Daymark/Models/.qwen-0.lock").is_file(),
                  "The local model lease must belong to the temporary home.")
        with study.tools(root, version):
            study.check_scope()
            stats = study.call("memory", "stats", project=study.project)
            check((stats["vectors"] > 0) == (backend == "qwen") and stats["pendingVectors"] == 0,
                  "Unexpected project vector coverage.")
            emit(scope={key: stats[key] for key in ("sources", "relationships", "vectors", "pendingVectors")})
            score(study, pairs, reverse, retry, radio, translated)
            check(not study.embedding or any(study.semantic), "No positive semantic scores.")
            emit(queries=len(study.timings), positiveSemanticRows=sum(study.semantic),
                 queriesWithSemanticRows=sum(n > 0 for n in study.semantic),
                 medianReceiptMs=round(median(study.timings), 2))
            check_disputes(study, pairs)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path, help="Trusted Daymark.app built with the Qwen3 helper")
    parser.add_argument("weights", type=Path, help="Pinned official Q8_0 GGUF file")
    parser.add_argument("--core", required=True, type=Path, help="Matching built DaymarkCore directory")
    parser.add_argument("--protocol", choices=[LEGACY, MODERN], default=MODERN)
    parser.add_argument("--radio", action="store_true", help="Use the cross-language radio corpus")
    options = parser.add_mutually_exclusive_group()
    options.add_argument("--reverse", action="store_true", help="Reverse question pairs")
    options.add_argument("--retry", action="store_true", help="Only run the shorter query follow-up")
    options.add_argument("--translate", action="store_true", help="Also test blinded radio translations")
    args = parser.parse_args()
    if args.translate and not args.radio:
        parser.error("Use --translate with --radio.")
    check((platform.system(), platform.machine()) == ("Darwin", "arm64"), "Use an Apple silicon Mac.")
    with tempfile.TemporaryDirectory(prefix="daymark-theatre-") as folder:
        compare(Path(folder).resolve(), args.app.expanduser().resolve(), args.weights.expanduser().absolute(),
                args.core.expanduser().resolve(), args.protocol, args.reverse, args.retry, args.radio, args.translate)
