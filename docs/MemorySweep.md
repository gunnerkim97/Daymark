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

## Library in the local disk image

The final replay used the Rust library bundled with Daymark 1.0.0. macOS reported loading the copy in the app’s Frameworks directory. The [raw counters](../MemoryEngine/benchmarks/large-1000000-packaged.json) cover one million 512-dimensional English sentences using the same 489 verified blocks. All three passes recovered **593/640** exact top-ten neighbors, matched the exact first result on **59/64** questions and returned **64/64** indexed probes first. The answer order remained stable within this run. Every returned question cosine passed the same numerical check.

| Pass | Median | 95th percentile | Longest | Total wall time | Process CPU | Major faults |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 20.56 ms | 437.92 ms | 2,512.18 ms | 6.08 s | 1.83 s | 45,012 |
| 2 | 20.39 ms | 21.39 ms | 21.54 ms | 1.30 s | 1.30 s | 0 |
| 3 | 20.51 ms | 21.58 ms | 22.76 ms | 1.32 s | 1.31 s | 0 |

The first lookup took 2.51 seconds. The first-pass median alone would hide that wait. The full job took 326.12 seconds including checking stored vectors, building the index, independent exhaustive scoring and replay. The process peaked at 4,513 MiB resident, including the benchmark’s reference data. This does not measure the app’s usual footprint. Encoding had already happened. The compact index occupied 2,337,353,048 bytes.

The engine can agree closely with an exhaustive vector search yet retrieve the wrong evidence for a question. See the [bilingual questions with missing answers](MemoryAbstention.md). For whole-workspace indexing and editing see the separate [million-record study](MemoryEvaluation.md#a-second-million-source-run).

## Why memory pressure can matter

In this balanced [partition](../MemoryEngine/src/ann.rs), the depth limit of 11 yields 2,048 cells with 488 or 489 vectors in each. A ten-result query probes 114 cells. Scoring those members reads about 109 MiB of vector values. [Compaction](../MemoryEngine/src/disk/merge.rs) groups vectors by relationship ID. [Search](../MemoryEngine/src/query.rs) follows the cell’s member indices, which can be spread across the mapping. This workload’s 2,337,353,048-byte index can place very different demands on resident memory and the filesystem cache.

The first four questions were the four slowest. Together they took **8.27 s**, with 1.06 s of process CPU and 60,607 major faults. That accounts for 76% of the first pass’s wall time and 84% of its major faults. The first question alone took 4.70 s and recorded 31,415 major faults. The third pass had zero major faults and completed every search within 30 ms.

These observations are consistent with a cost for bringing mapped pages into memory. The counts come from macOS `getrusage` and aggregate all process mappings. They cannot identify which file supplied a page. The Mac’s caches remained active throughout. Load varied and the original study lacked per-call counters. The earlier 5.58 s tail remains unexplained. For an interactive client, measure an initial lookup separately, run it off the main thread and allow cancellation. The warmed 24.53 ms figure alone would hide that first wait.

## Reproduce

To verify both saved reports offline without installing a model, run `python3 -B scripts/memory/check_sweeps.py`. It checks the order of the recorded timing rows, recomputes the aggregates and compares the reported accuracy. It cannot recover individual result IDs or recompute cosines from counters alone. Add `--replay PATH` to check a new run for the same workload and accuracy.

Run on macOS with the English sentence model installed. Keep the same reference directory for the initial encoding and subsequent runs. The optional repeat setting writes a separate report.

```sh
DAYMARK_ANN_SWEEPS=3 MemoryEngine/scripts/benchmark.sh large 1000000
```

The default output path is `.build/memory-rust/measurements/large-1000000-sweeps-3.json`. Use `DAYMARK_ANN_SCRATCH` for a different reference directory. The [complete replay](../MemoryEngine/benchmarks/large-1000000-sweeps-3.json) retains the original top-level fields for pass one. Each pass includes all 64 question rows in `ann` and all 64 indexed-sentence checks in `self`, in query order. The median is the 32nd sorted value and the 95th percentile is the 61st. There is no warm-up exclusion or rejected slow sample.

Measurements came from a 16 GB M1 Pro running macOS 26.6.2 on 15 December 2026 in Seoul. Both runs used the same Rust library, at reduced scheduling priority with `nice -n 4`, alongside other development work. Later route and projection features are outside that measured build. Repeating the command on another version or under different load can change the results.
