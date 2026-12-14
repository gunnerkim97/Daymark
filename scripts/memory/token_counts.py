"""Offline Qwen3 vocabulary count. All scenarios use temporary workspaces."""
import contextlib
import hashlib
import json
import os
from pathlib import Path
import stat
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Tests" / "CLI"))
from memory_handoffs import study, assemble, LEGACY, MODERN

DIGEST = "06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439"


@contextlib.contextmanager
def counter(binary, path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, "rb") as weights:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_size != 639150592:
            raise ValueError("Expected the local Qwen3 Embedding 0.6B Q8_0 file")
        digest = hashlib.sha256()
        for part in iter(lambda: weights.read(1024 * 1024), b""):
            digest.update(part)
        if digest.hexdigest() != DIGEST:
            raise ValueError("Unexpected local Qwen3 model digest")
        weights.seek(0)
        with subprocess.Popen([binary, str(fd)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              pass_fds=(fd,), env={"PATH": "/usr/bin:/bin"}) as process:
            def count(text):
                data = text.encode("utf-8")
                process.stdin.write(struct.pack("<I", len(data)) + data)
                process.stdin.flush()
                result = process.stdout.read(4)
                if len(result) != 4:
                    raise RuntimeError("Token counter stopped")
                return struct.unpack("<I", result)[0]

            assert count("") == 0 and count("Hello") == 1
            assert count("<|endoftext|>") > 1 and count("인쇄실") > 0
            try:
                yield count
            finally:
                process.stdin.close()
                if process.wait(timeout=15):
                    raise RuntimeError("Counter failed")


def measure(count, protocol):
    total = {mode: dict(estimated=0, vocabulary=0, payload=0, over=0, maximumExcess=0, selections=0)
             for mode in ("direct", "delta", "numbered", "numberedDelta", "capped")}
    previous = None
    common = 0
    reconstructions = 0

    def observe(request, full, update, run):
        nonlocal previous, common, reconstructions
        numbered = run(**request, numbered=True)
        capped = run(**request, numbered=True, bytes=request["budget"])
        assert len(capped["context"].encode("utf-8")) <= request["budget"]
        if full is update:
            delta = numbered
        else:
            delta = run(**request, numbered=True, reuse=previous["receipt"])
            assert assemble(previous, delta)["context"] == numbered["context"]
            reconstructions += 1
        previous = numbered
        short = [json.loads(line) for line in numbered["context"].split("\n")[1:]]
        long = [json.loads(line) for line in full["context"].split("\n")[1:]]
        assert all(row["id"] == str(i + 1) for i, row in enumerate(short))
        assert len(short) >= len(long)
        for a, b in zip(short, long):
            for field in ("claim", "kind", "trust", "conflict", "quote", "reviewedFirsthandRecords"):
                assert a.get(field) == b.get(field)
            common += 1
        for candidate in (numbered, delta, capped):
            assert "RestrictedPaper" not in str(candidate) and "PrivateDye" not in str(candidate)
        for key, response in (("direct", full), ("delta", update), ("numbered", numbered),
                              ("numberedDelta", delta), ("capped", capped)):
            item = total[key]
            n = count(response["context"])
            item["estimated"] += response["estimatedTokens"]
            item["vocabulary"] += n
            item["payload"] += count(json.dumps(response, ensure_ascii=False, separators=(",", ":")))
            item["selections"] += response.get("fresh", response["count"])
            extra = n - request["budget"]
            if extra > 0:
                item["over"] += 1
                item["maximumExcess"] = max(extra, item["maximumExcess"])

    with tempfile.TemporaryDirectory(prefix="daymark-count-") as folder:
        os.environ["DAYMARK_DATABASE"] = str(Path(folder) / "test.sqlite")
        study(protocol, observe)
        assert reconstructions == 97
        print(json.dumps(dict(protocol=protocol, tokenCounts=total, unchangedRows=common,
                              numberedReassembled=reconstructions)), flush=True)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        raise SystemExit("Run scripts/memory/token-counts.sh with a verified local Qwen3 GGUF")
    with counter(sys.argv[2], sys.argv[3]) as count:
        for mode in ("CLI", LEGACY, MODERN):
            measure(count, mode)
