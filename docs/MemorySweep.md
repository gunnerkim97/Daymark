# Repeating a million-vector search

Daymark’s [first million-vector study](../MemoryEngine/benchmarks/large-1000000.json) returned a 29.58 ms median and a 5,575.63 ms 95th percentile. Both came from the same 64 searches. This follow-up checks whether the same result sets can have very different response times. It covers single-field English retrieval with one synthetic project.

## Three passes through one index

The second run reused 489 blocks of [Apple sentence embeddings](../MemoryEngine/benchmarks/LargeCorpus.swift) and verified their SHA-256 digests again. It built a fresh Rust index and scored all 64 questions against all one million vectors in Accelerate before sending any query. Each pass used the same order. A separate search for each indexed sentence followed its question. These extra searches can warm the next query.

Every pass preserved the ordered IDs and recovered 593 of 640 exact neighbors. The first result matched the exact winner on 59 of 64 questions. Each of the 64 sampled indexed sentences returned itself first. All 1,920 reported question cosines agreed with independent dot products within 0.00001. The table covers the 64 questions per pass.

| Pass | Median | 95th percentile | Longest | Total wall time | Process CPU | Major faults |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 30.04 ms | 996.22 ms | 4,696.99 ms | 10.91 s | 2.55 s | 71,988 |
| 2 | 23.93 ms | 44.57 ms | 71.87 ms | 1.70 s | 1.50 s | 1,133 |
| 3 | 21.79 ms | 24.53 ms | 29.82 ms | 1.41 s | 1.39 s | 0 |

The timed span starts after preparing the query vector and ends when the Swift caller has decoded the Rust reply. It includes request serialization, interprocess locking, nearest-neighbor search and result handling. The counters in [SearchSweep.swift](../MemoryEngine/benchmarks/SearchSweep.swift) sample the entire test process just outside that span. They exclude the exact reference calculation, cosine checks and file reads to prepare the next query. CPU time can include other threads in the same process.

## Why memory pressure can matter

In this balanced [partition](../MemoryEngine/src/ann.rs), the depth limit of 11 yields 2,048 cells with 488 or 489 vectors in each. A ten-result query probes 114 cells. Scoring those members reads about 109 MiB of vector values. [Compaction](../MemoryEngine/src/disk/merge.rs) groups vectors by relationship ID. [Search](../MemoryEngine/src/query.rs) follows the cell’s member indices, which can be spread across the mapping. This workload’s 2,337,353,048-byte index can place very different demands on resident memory and the filesystem cache.

The first four questions were the four slowest. Together they took **8.27 s**, with 1.06 s of process CPU and 60,607 major faults. That accounts for 76% of the first pass’s wall time and 84% of its major faults. The first question alone took 4.70 s and recorded 31,415 major faults. The third pass had zero major faults and completed every search within 30 ms.

These observations are consistent with a cost for bringing mapped pages into memory. The counts come from macOS `getrusage` and aggregate all process mappings. They cannot identify which file supplied a page. The Mac’s caches remained active throughout. Load varied and the original study lacked per-call counters. The earlier 5.58 s tail remains unexplained. For an interactive client, measure an initial lookup separately, run it off the main thread and allow cancellation. The warmed 24.53 ms figure alone would hide that first wait.

## Reproduce

Run on macOS with the English sentence model installed. Keep the same reference directory for the initial encoding and subsequent runs. The optional repeat setting writes a separate report.

```sh
DAYMARK_ANN_SWEEPS=3 MemoryEngine/scripts/benchmark.sh large 1000000
```

The default output path is `.build/memory-rust/measurements/large-1000000-sweeps-3.json`. Use `DAYMARK_ANN_SCRATCH` for a different reference directory. The [complete replay](../MemoryEngine/benchmarks/large-1000000-sweeps-3.json) retains the original top-level fields for pass one. Each pass includes all 64 question rows in `ann` and all 64 indexed-sentence checks in `self`, in query order. The median is the 32nd sorted value and the 95th percentile is the 61st. There is no warm-up exclusion or rejected slow sample.

Measurements came from a 16 GB M1 Pro running macOS 26.6.2 on 15 December 2026 in Seoul. Both runs used the same Rust library, at reduced scheduling priority with `nice -n 4`, alongside other development work. Later route and projection features are outside that measured build. Repeating the command on another version or under different load can change the results.
