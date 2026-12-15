# Evaluating Memory

These are local measurements on an Apple M1 Pro Mac with 16 GB of memory, macOS 26.6.2 and Swift 6.3.2 in the package’s Swift 5 language mode. The study used optimized Swift and Rust builds. It ran on 15 December 2026 in Seoul while other builds were running. Timings and memory usage describe this machine and workload. They are not guarantees.

For tests of **generated answers**, including false refusals, see the [English and Korean answer study](MemoryAnswerEvaluation.md). The measurements below focus on finding and assembling sources.

## Can it find the right source?

[BriefingStudy.swift](../scripts/memory/BriefingStudy.swift) creates two temporary workspaces. Each has 24 short notes in one language. Each [held-out case](../scripts/embeddings/holdout.json) has English and Korean versions of a passage and a paraphrased question. Each question has one designated relevant source. There are 24 underlying subjects and 96 language combinations. Repeated translations of a subject are correlated. The corpus is too small to predict performance on a personal archive.

All engines receive the same source notes. The earlier [Library Recall](Recall.md) implementation receives the full question verbatim. Memory projects structured and passage claims, optionally embeds their different representations, retrieves candidates, reranks and assembles up to three results within 500 estimated tokens. The study also reopens the receipt and compares the returned context byte for byte.

| Question → notes | Earlier Recall | Memory without vectors | Apple | Multilingual E5 | Qwen3 |
| --- | ---: | ---: | ---: | ---: | ---: |
| English → English | 0 / 0 | 0 / 0 | 6 / 16 | 21 / 24 | 24 / 24 |
| English → Korean | 0 / 0 | 0 / 0 | — | 8 / 16 | 20 / 22 |
| Korean → English | 0 / 0 | 0 / 0 | — | 16 / 20 | 23 / 24 |
| Korean → Korean | 0 / 0 | 1 / 2 | 10 / 13 | 11 / 14 | 16 / 24 |

Each cell gives the number of questions with the intended note **first / anywhere in the first three**, out of 24. Apple uses separate English and Korean spaces. No cross-language Apple score is reported.

| Method | Queries | Precision at 1 | Recall at 3 | Median / p95 | Quoted spans present in source |
| --- | ---: | ---: | ---: | ---: | ---: |
| Earlier Recall | 96 | 0% | 0% | Unmeasured | No retrieved target |
| Memory without vectors | 96 | 1.0% | 2.1% | 3.77 / 7.26 ms | 53 of 53 |
| Apple, same language only | 48 | 33.3% | 60.4% | 28.63 / 35.89 ms | 144 of 144 |
| Multilingual E5 | 96 | 58.3% | 77.1% | 17.90 / 22.84 ms | 288 of 288 |
| Qwen3 | 96 | 86.5% | 97.9% | 30.57 / 38.25 ms | 288 of 288 |

Precision at one counts a missing answer as a miss. Recall at three credits a target once, even if it occurs more than once. Latency uses the receipt measurement, from request validation to assembled context, before writing the receipt. It includes query embedding where used. The citation check verifies literal membership in the indicated source. It does not test entailment, the validity of model interpretations or whether the answer to the question is correct.

Recall's strict matching requires words close together. It is useful when the wording is known. In the separate [development set](../scripts/embeddings/relevance.json), Recall and text-only Memory each placed the intended source first on all 16 same-language literal questions. The paraphrase workload deliberately stresses a different task. The Atlas and session studies use separate datasets. Do not pool their scores.

## What did the models consume?

| Method | Passage inputs, English / Korean | Estimated selected / baseline tokens | Measured encoder input tokens | Peak resident memory |
| --- | ---: | ---: | ---: | ---: |
| Memory without vectors | 0 / 0 | 6,810 / 87,984 | 0 | Swift 16.4 MiB |
| Apple | 81 / 48 | 17,453 / 43,992 | Unavailable | Swift 97.7 MiB |
| E5 small, ONNX Runtime | 81 / 72 | 34,534 / 87,984 | 5,192 | Server 1,370.7 MiB, Swift 25.2 MiB |
| Qwen3 0.6B Q8_0, llama.cpp b13265 | 81 / 72 | 35,419 / 87,984 | 6,185 | Largest child 1,205.6 MiB |

Qwen3 used Metal with 29 of 29 layers offloaded. Server readiness took 0.87 s. Building the English representations took 1.73 s and the Korean ones 1.53 s. The equivalent E5 times were 1.33 s and 1.16 s. One note can produce many passages, claims and vectors. Here the English and Korean workspaces contained 27 and 24 claims respectively.

E5 counts tokenizer inputs including prefixes and special tokens. Qwen3 reports llama.cpp prompt tokens for the temporary encoder server. No generative model received the assembled briefings. The selected context and baseline estimates use UTF-8 bytes divided by three and rounded up. The baseline includes each indexed source title and one excerpt per distinct indexed location in the retrieval scope. Qwen3 reduced this estimate by 59.7%. These estimates differ from exact generation tokens or an invoice. Fewer tokens from an empty result do not imply better efficiency. The memory measurements also have different process boundaries.

## Whole-workspace indexing

[WorkspaceScale.swift](../scripts/memory/WorkspaceScale.swift) creates a mix of project, task and note records. The indexing timer starts after the source commit. Embeddings are off to isolate projection, extraction, indexing and retrieval costs. Warm measurements use 21 repeats per query. The first read opens fresh connections in the same process. Operating system file caches may still be warm.

| Sources | Active links | Initial build | First read | One-source edit | Dashboard statistics | Catalog / Rust | Peak RSS |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 | 21,200 | 17.143 s | 56 ms | 437 ms | 45 ms | 83.81 / 8.43 MB | 133.2 MiB |
| 100,000 | 212,000 | 317.466 s | 83 ms | 1.823 s | 176 ms | 838.95 / 84.74 MB | 445.4 MiB |

| Query | 10,000 median / p95 | 100,000 median / p95 |
| --- | ---: | ---: |
| KestrelPilot | 38.8 / 96.7 ms | 52.4 / 57.2 ms |
| planning notes | 39.4 / 55.3 ms | 58.5 / 64.2 ms |
| 표지판 | 42.1 / 120.5 ms | 57.2 / 60.3 ms |

Each edit updated one source and three relationships without a complete rebuild. The old 100,000-record layout took 73.364 s to collect statistics and used 1,563.72 MB for the catalog. Covering indexes and more compact projected tables reduced that query cost considerably. Under shared machine load, the smaller workload saw higher tail latency on two queries. Initial indexing and large updates still warrant attention. The [million-edge study](MemoryEngine.md#measurements-on-this-mac) tested the Rust layer separately. A million fully ingested Mac records with multiple vectors per fact have not been demonstrated.

## Reproduce

Use the Swift and Rust prerequisites described in the repository. Start in its root. Model downloads are separate from measurement. The built-in study never connects to an existing model endpoint. For optional model setup and exact versions, see [embedding setup](Embeddings.md).

```sh
scripts/memory/study.sh text
scripts/memory/study.sh text --development
scripts/memory/study.sh apple
scripts/memory/study.sh e5
scripts/memory/study.sh qwen "$LLAMA_SERVER" "$QWEN_GGUF"
scripts/memory/study.sh scale 10000
scripts/memory/study.sh scale 100000
```

The optional server studies use a fresh loopback port and stop their own server on completion. The launcher checks the Qwen3 weights digest. The E5 runner uses its verified local model and tokenizer. Check the printed number of vector queries and any fallback reports before recording results. The release study reran all four retrieval paths, the text development set and a 1,000-record smoke test. The larger scale runs used the same Swift study linked directly to the release library before the command wrapper was added.

### Follow-up on initial indexing

After the additional source-permission rules in `55cb6ab`, two release runs with 10,000 synthetic records took 8.650 s and 7.756 s to build the index. Repeating those runs with the changes below took 5.972 s and 5.897 s. Maximum resident memory rose from about 140–143 MiB to 186–188 MiB. These runs were on the same Mac with other builds in progress. Fixture UUIDs, dates and machine load vary. No vectors were requested.

The 100,000-source run produced 212,000 relationships and 189,629 nodes in 104.317 s. The catalog occupied 819.77 MB and the Rust index 84.74 MB. The process reached 529 MiB resident. A first briefing took 1.225 s. Warm median and p95 time were 92 and 110 ms for KestrelPilot, 100 and 150 ms for planning notes, and 86 and 134 ms for 표지판. One edit updated a single source and three facts in 2.502 s. Statistics took 359 ms. Initial construction improved in this run, while warm timings and memory use merit more work. The separate million-edge measurement in [the engine study](MemoryEngine.md) covers Rust alone.

The catalog reuses at most 80 prepared statements on a connection. Borrowing removes the statement from the pool until its cursor and bindings are cleared. The first pass on an empty catalog skips obsolete-row cleanup. For an empty build with at least 8,192 sources, nine secondary indexes are created after the rows, within the same transaction. Constraints and lookups required during the import stay live. Non-vector Rust updates are grouped by both record count and input size. Changes that remove a live row trigger compaction even after a batch is flushed.

A forced interruption after clearing the Rust index and deferring SQL indexes rolled back the catalog data and schema. The next reader observed the generation mismatch and rebuilt the missing Rust view from the workspace. This test establishes recovery of current sources. Derived receipts and cached embeddings can be discarded during the rebuild.

### Reusing record counts during repeated queries

On a single database connection, repeated source scans can reuse two numbers per kind, the count and the highest sequence. The lookup requires a pinned read snapshot. It checks both SQLite’s [connection-local data version](https://www.sqlite.org/pragma.html#pragma_data_version) for other writers and [total changes](https://www.sqlite.org/c3ref/total_changes.html) for local writes. Outside an existing read, in a write transaction or in a savepoint, the scan reads the rows directly. Source permissions, project restrictions and returned facts are still evaluated afresh.

With the revised ranking from `555431f` and count reuse, a new 100,000-source run measured warm medians of 59, 71 and 77 ms in the same query order as above. The corresponding p95 times were 74, 182 and 112 ms. Building took 147.423 s, a one-record edit took 2.543 s, and statistics took 182 ms. Other builds ran concurrently. The change in ranking, fluctuating load and randomly generated records prevent attributing a precise speedup to this one optimization.

Regression tests cover a writer committing while another client holds a read snapshot, deletion of an older row while the newest sequence stays unchanged, 30 replacements, a nested rollback and revocation after a receipt was opened repeatedly. A deleted source is absent from the replay. Revoking access through the policy removes the receipt itself.

### Per-project totals and larger workspaces

After the transactional source totals change in `d246749`, the study also verifies the exact target in its project, a smaller in-scope baseline and the absence of the replaced text after one edit. Each source contributes its projected text once to the baseline. The project and global totals update in the same catalog transaction as its projection. A disallowed or fully forgotten record contributes zero.

| Synthetic sources | Relationships | Indexing | First query | One edit | Statistics | Catalog / Rust | Peak RSS |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 10,000 | 21,200 | 6.315 s | 19 ms | 0.215 s | 16 ms | 82.02 / 8.58 MB | 189 MiB |
| 100,000 | 212,000 | 89.125 s | 39 ms | 1.954 s | 140 ms | 819.73 / 86.18 MB | 649 MiB |
| 250,000 | 530,000 | 411.860 s | 211 ms | 5.443 s | 374 ms | 2,050.95 / 216.17 MB | 1,174 MiB |
| 1,000,000 | 2,120,000 | 7,279.035 s | 944 ms | 61.340 s | 4,613 ms | 8,206.50 / 865.69 MB | 1,700 MiB |

| Warm briefing | 10,000 median / p95 | 100,000 median / p95 | 250,000 median / p95 | 1,000,000 median / p95 |
|---|---:|---:|---:|---:|
| KestrelPilot | 12.23 / 17.52 ms | 9.39 / 10.83 ms | 9.41 / 11.08 ms | 22.29 / 47.40 ms |
| planning notes | 17.25 / 19.70 ms | 17.55 / 18.22 ms | 17.93 / 19.24 ms | 57.76 / 137.70 ms |
| 표지판 | 17.03 / 20.53 ms | 16.44 / 18.49 ms | 16.65 / 17.20 ms | 58.25 / 112.09 ms |

These are release runs with 21 repetitions per query, concurrent builds, randomly generated record IDs and embeddings off. The mix includes a small set of repeated phrases and one rare identifier. It measures access and invalidation costs. It cannot establish relevance on a personal archive. A first query opens a fresh connection without flushing the OS cache. The high edit cost includes compacting the Rust snapshot to retire old bytes even though only three facts changed. The 250,000-source baseline was 10,681,247 estimated tokens overall and 10,221 for the selected project.

The one-million-source run used the earlier Rust engine, before the [compaction update](MemoryCompaction.md). It projected 1,896,029 distinct nodes. The global and project baselines were 42,859,383 and 10,254 estimated tokens. The first briefing found the intended note first and the project check returned only in-scope results. Replacing that note invalidated the old identifier without a full rebuild. The cost of doing so was substantial.

The complete job took 7,372.65 seconds of wall time with 1,721.69 seconds of user CPU and 928.86 seconds of system CPU on the M1 Pro. Peak resident size was 1,782,824,960 bytes and the OS reported a peak memory footprint of 2,569,260,680 bytes. Builds and the independent vector study ran at the same time. The measurements describe this run on a busy Mac. Extrapolating a speedup from smaller databases would be unreliable.

### A second million-source run

The second run used the [revised compaction code](MemoryCompaction.md) on the same M1 Pro. It measured one note edit after building the index. Synchronizing that change took **4.081 seconds**. Three facts changed for one source, the previous identifier stopped matching and the engine reported no full rebuild. The first run took **61.340 seconds** for the corresponding update. Peak resident memory was higher in the second run.

| Measurement | First run | Second run |
| --- | ---: | ---: |
| Source records | 1,000,000 | 1,000,000 |
| Relationships | 2,120,000 | 2,120,000 |
| Nodes | 1,896,029 | 1,896,029 |
| Initial indexing | 7,279.035 s | 6,684.363 s |
| First briefing on a new connection | 944 ms | 868 ms |
| KestrelPilot median / p95 | 22.29 / 47.40 ms | 9.63 / 10.52 ms |
| planning notes median / p95 | 57.76 / 137.70 ms | 23.91 / 28.60 ms |
| 표지판 median / p95 | 58.25 / 112.09 ms | 21.91 / 25.67 ms |
| One synchronization after saving an edit | 61.340 s | 4.081 s |
| Statistics | 4,613 ms | 1,495 ms |
| Catalog / Rust files | 8,206.50 / 865.69 MB | 8,206.62 / 865.69 MB |
| Peak resident memory | 1,700 MiB | 2,748 MiB |
| Peak memory footprint reported by macOS | 2,450 MiB | 2,158 MiB |
| Elapsed / user CPU / system CPU | 7,372.65 / 1,721.69 / 928.86 s | 6,752.56 / 1,483.61 / 938.35 s |

Both first briefings found the intended note at rank one. The scoped comparison again counted an estimated 10,254 tokens against 42,859,383 globally. Each warm query had 21 repetitions. Neither run flushed the operating system caches. Random IDs, shared machine load and one edit per run limit comparisons. The two memory counters describe different costs and moved in opposite directions. For a repeated comparison on a single existing workspace see [36 edits at 50,000 records](MemoryCompaction.md#upgrading-one-workspace-in-place).

The second build combined the DaymarkCore sources of `d246749` without the change in `900e83a` (Git tree `c3aa068ba3d2fee0c35ea57a2900c999db9bd9fd`) and a separate Rust build. Its disk, merge, store and view files match `8af0651`. Two other Rust sources changed in that build directory during the study, so the precise revision of the entire library cannot be certified. These numbers describe the development runs. The [packaged library replay](MemorySweep.md) measures a different workload.

To repeat with your current sources use `scripts/memory/study.sh scale 1000000`. The fixture requires over 54 GB of free space on the temporary volume and removes its synthetic workspace on exit. Embeddings are off. Combining a million source records with vectors on every fact remains unmeasured.
