#!/usr/bin/env python3
"""Audit the saved million-vector measurements offline with Python 3.9+.

Run without arguments for the two reference reports. Use --replay FILE to
compare another run of the same three-pass workload against both of them.
No model, database, network connection or Swift build is needed.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path


BENCHMARKS = Path(__file__).resolve().parents[2] / "MemoryEngine" / "benchmarks"
# Hash the ordered integer samples, independently of pretty printing. This
# detects reordered calls and counter changes invisible in the aggregates.
REPORTS = (
    ("Earlier", "large-1000000-sweeps-3.json", "e754e77016d41e16bd5f2f6d4ada16bff739aabc09c5e8bae8970467eabff181"),
    ("Packaged", "large-1000000-packaged.json", "c91f49450b991666b0df76e6b616a37ed93f01b459dd577097515c1489ebf791"),
)
COLUMNS = ["wall_ns", "user_us", "system_us", "minor_faults", "major_faults", "switches"]
QUERIES = 64
HITS = 593
EXPECTED = dict(count=1_000_000, dimension=512, revision=1, model="NLEmbedding.sentenceEmbedding(english)",
                queries=QUERIES, verified=QUERIES * 10, recall_at_10=HITS / (QUERIES * 10),
                top_one_matches=59, self_first=QUERIES)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def unique(pairs):
    obj = dict(pairs)
    require(len(obj) == len(pairs), "duplicate JSON key")
    return obj


def positive(value):
    return type(value) in (int, float) and math.isfinite(value) and value > 0


def summarize(group, label):
    require(isinstance(group, dict) and group.get("columns") == COLUMNS, f"{label} unexpected columns or units")
    rows = group.get("rows")
    require(isinstance(rows, list) and len(rows) == QUERIES, f"{label} expected {QUERIES} rows")
    for index, row in enumerate(rows, 1):
        require(isinstance(row, list) and len(row) == len(COLUMNS) and
                all(type(x) is int and x >= 0 for x in row) and row[0] > 0, f"{label} invalid row {index}")
    # Match Workload.swift's lower median and nearest-rank 95th percentile.
    ns = sorted(row[0] for row in rows)
    ms = dict(p50_ms=ns[(QUERIES - 1) // 2] / 1e6, p95_ms=ns[math.ceil(.95 * QUERIES) - 1] / 1e6,
              max_ms=ns[-1] / 1e6, wall_ms=sum(ns) / 1e6,
              process_cpu_ms=sum(row[1] + row[2] for row in rows) / 1000)
    for field, value in ms.items():
        # Swift sums converted doubles. Allow the rounding error of 64 terms.
        require(positive(group.get(field)) and math.isclose(group[field], value, rel_tol=0, abs_tol=1e-9),
                f"{label} {field} disagrees with samples")
    faults = sum(row[4] for row in rows)
    require(type(group.get("major_faults")) is int and group["major_faults"] == faults,
            f"{label} major faults disagree with samples")
    return dict(ms, major_faults=faults)


def verify(data, digest=None):
    require(isinstance(data, dict), "expected a JSON report")
    for key, expected in EXPECTED.items():
        require(type(data.get(key)) is type(expected) and data[key] == expected, f"expected {key} = {expected}")
    for key in ("apply_s", "batch_reference_s", "compact_s", "encoding_or_check_s", "process_peak_rss_mib"):
        require(positive(data.get(key)), f"invalid {key}")
    require(type(data.get("bytes")) is int and data["bytes"] > 0, "invalid index size")
    require(type(data.get("fresh")) is int and 0 <= data["fresh"] <= data["count"], "invalid fresh count")
    passes = data.get("sweeps")
    require(isinstance(passes, list) and len(passes) == 3, "expected three passes")
    results, samples = [], []
    for number, sweep in enumerate(passes, 1):
        require(isinstance(sweep, dict) and type(sweep.get("sweep")) is int and sweep["sweep"] == number,
                f"expected pass {number} in order")
        for kind in ("ann", "self"):
            stats = summarize(sweep.get(kind), f"pass {number} {kind}")
            samples.append(sweep[kind]["rows"])
            if kind == "ann":
                results.append(stats)
    require(data.get("ann_with_ffi") == {key: results[0][key] for key in ("p50_ms", "p95_ms")},
            "top-level question timings disagree with pass one")
    if digest:
        ordered = json.dumps(samples, separators=(",", ":")).encode()
        require(hashlib.sha256(ordered).hexdigest() == digest, "saved samples or their order changed")
        require(data["fresh"] == 0 and data["bytes"] == 2_337_353_048, "saved index metadata changed")
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--replay", type=Path, help="Additional three-pass JSON to check without a pinned sample hash")
    args = parser.parse_args()
    inputs = [(name, BENCHMARKS / filename, digest) for name, filename, digest in REPORTS]
    if args.replay:
        inputs.append(("Replay", args.replay, None))
    summaries = []
    for name, path, digest in inputs:
        try:
            data = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique)
            summaries.append((name, verify(data, digest)))
        except (OSError, ValueError, OverflowError, RecursionError) as exc:
            parser.exit(1, f"{path.name} failed verification. {exc}\n")

    print("Each report passed 3 × 64 question timings and 3 × 64 indexed-sentence timings.")
    print("Reported agreement with exact search   593/640 neighbors   59/64 winners   64/64 self matches")
    print("Questions  Pass     p50 ms     p95 ms     Max ms    Wall s     CPU s   Major faults")
    for name, passes in summaries:
        for i, r in enumerate(passes, 1):
            print(f"{name:10}{i:5} {r['p50_ms']:10.2f} {r['p95_ms']:10.2f} {r['max_ms']:10.2f}"
                  f" {r['wall_ms']/1000:9.2f} {r['process_cpu_ms']/1000:9.2f} {r['major_faults']:14,}")
    print("Only the benchmark checks IDs and cosines. The reports retain aggregate matches and process counters.")
    print("Cache state and load can vary. Timings do not establish a speedup or relevance to a personal archive.")


if __name__ == "__main__":
    main()
