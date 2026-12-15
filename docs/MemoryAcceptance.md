# Daymark Memory acceptance review

Memory starts disabled. Open [Memory → Try Memory](Memory.md#try-a-temporary-example) for a two-step question in English or Korean. A scripted worker uses the native graph in a disposable database. The example needs no model or account and leaves personal settings untouched.

## Try a handoff in a new workspace

1. Create a project and assign a task to it. In **Memory → Choose sources**, select Projects, Tasks and Memory entries. Turn off embeddings and enable Memory.
2. In that project, choose **Add memory**. Enter `Harbor portraits`, `has owner` and `Mina` with a short explanation. Search for `Harbor portraits` and check the evidence. Try a second owner to see a conflict.
3. Approve [one agent connection](AgentMemory.md) for the task’s project or configure the [read-only Memory preset](MemoryTools.md). Save the tool project restriction. A page filter alone cannot restrict clients.
4. Review **Exact message** in the desktop composer. Tools can request `memory session_start` and fetch supporting passages with `memory evidence`. Enable proposals only to leave a handoff. In [Agent history](MemoryOutcomes.md), choose **Review** beside **Worker outcomes** to decide what carries forward.
5. Repeat after confirming a next step. Check the original receipt in [Session review](MemoryImpact.md). A client retaining the earlier context may request [changed lines](MemoryHandoffs.md). On denied access, stop and discard that context.

## Implementation and limits

| Area | What runs today | What to check |
| --- | --- | --- |
| Storage | SQLite keeps originals, grants and review decisions. A separate [catalog](../Sources/DaymarkCore/Memory/MemoryCatalog.swift) keeps derived evidence, vectors and receipts. The [Rust engine](MemoryEngine.md) maps typed graph rows, adjacency, BM25 postings and vector cells into memory. | The [C interface](../MemoryEngine/include/daymark_memory.h) returns candidates. Swift checks scope and versions. Index files contain readable text. Keep them private and rebuild after recovery. |
| Updates | The [synchronizer](../Sources/DaymarkCore/Memory/MemoryService.swift) tracks changed records and dependencies. The [Rust store](../MemoryEngine/src/store.rs) uses process locks, a checksummed journal and atomic snapshot replacement. | Interruption tests cover process failures and generation mismatch. Hardware failure remains untested. Rebuilding or changing permissions can clear cached vectors and up to 1,000 retained receipts. |
| Claims | [Adapters](MemoryProviders.md) extract directed, dated claims with source IDs, revisions, locations, quotations and review state. [Source tracing](MemoryOrigins.md) can group several reports of one account. | Automatic extraction covers structured fields and recognized patterns. Optional [model suggestions](MemoryExtraction.md) require a reviewed request and separate confirmation. A literal quotation can support a mistaken interpretation. |
| Retrieval | Rust combines lexical and semantic ranks and spreads activation through nearby links. [Swift ranking](../Sources/DaymarkCore/Memory/MemoryRanking.swift) considers names, trust, recency, task context, [project priorities](MemoryPriorities.md) and redundancy. | Search supports four hops. [Explicit routes](MemoryRoutes.md) support 16. A crowded neighborhood can exceed search limits. Recheck disputed premises in [Compare dates](MemoryIntervals.md). |
| Semantics | Up to five [representations](../Sources/DaymarkCore/Memory/MemoryVectors.swift) per claim can cover relationships, evidence, names and context. [Options](Embeddings.md) include Apple models, a local Qwen helper on Apple silicon and compatible servers. | Qwen weights are separate. Cross-language retrieval needs a multilingual model. Check the fallback label. When a server changes weights under the same ID, change the revision. |
| Sessions | The [tools](../Sources/DaymarkCLI/MemoryTools.swift) expose 16 read actions and two optional proposal actions. Seven [outcome types](../Sources/DaymarkCore/Memory/MemorySession.swift) cover facts, events, methods, preferences, decisions, failures and next steps. | A worker cannot confirm its proposals. Codex, Claude Code, Gemini CLI and other agents need a tool request or an approved connection. A receipt records preparation and cannot prove delivery. |
| Inspection | [Atlas](MemoryAtlas.md) separates relationships, similarity and chronology. [Topics](MemoryTopics.md) maps 160 items per page. Memory and Briefing history widgets open records or receipts. [Statistics](../Sources/DaymarkCore/Memory/MemoryStats.swift) cover reviews, conflicts, coverage, latency, storage and estimated token use. | Use cosine scores for comparisons. The 160-item test map retained 43.2% of the variation in two dimensions. |

## Private approvals

Diary grants cover one saved revision. A run also needs the task project authorized at approval. Renaming the project keeps the approval. Moving the task or removing its assignment leaves the old grant inactive in the new scope. Approve it again to share it there. Earlier replies and comparison inputs each require a valid grant.

A run grant stores a record key, a revision digest and a digest of the project assignment. A run title can include the opening of the prompt. Output can repeat earlier briefings. Check both before sharing.

Older run grants lack the project binding. The next synchronization rebuilds the affected index. Those runs need fresh approval. Existing tasks, runs and diary entries stay in place. See the [transfer regressions](../Tests/DaymarkCoreTests/MemoryRunScopeTests.swift) and [authorization audit](audits/memory-privacy.md). Removing a source cannot retract earlier exports, provider messages, backups or independent copies in other records.

## What the measurements establish

These studies used synthetic records on an M1 Pro across different builds. Answer quality on a private archive remains unmeasured.

| Workload | Observation | Limit |
| --- | --- | --- |
| [Cited answers and refusals](MemoryAnswerEvaluation.md) | Daymark checks quoted claims in Rust and offers an independently approved review. The study separates English and Korean answer accuracy, false refusals and model failures. | These synthetic prompts used one local model. The independent review can repeat a mistake. Follow the original sources. |
| [96 bilingual queries](research/local-qwen.md) | Local Qwen placed the target first 83 times and in the first three 94 times. All 170 quotations matched their sources. Median retrieval took 40.70 ms. | The 96 questions cover 24 topics. Quotation matches establish traceability. |
| [50 follow-up questions](MemoryValidation.md) | Library Recall recovered 13 of 49 required passages, revised text Memory 37 and revised Qwen 45. Precision on answerable questions was 13/18, 37/126 and 45/146 respectively. | Qwen returned related material on seven of ten unsupported questions. Greater coverage here came with more irrelevant context. |
| [When the answer is missing](MemoryAbstention.md) | English and Korean questions found 40 of 42 required passages. All four denials and four disputes remained visible. | With embeddings off, 14–16 of 32 unanswerable questions retrieved identical context to the paired answerable question. A resolved citation can still miss the detail requested. |
| [20 cross-language pairs](MemoryAbstention.md#another-project) | Both tools recovered 4/24 required quotations with text and 23/24 with local Qwen. First-place hits rose from 2/20 to 17/20. | Qwen returned rows on all 18 unanswerable questions. A cooking programme's audience requirement displaced a gardening programme's denial. |
| [Independent translations](MemoryTranslations.md) | Across the original and translated calls, both tools recovered 24/24 required quotations with or without embeddings. All 64 old positions became unavailable after scope changes. | Double the retrieval budget. Qwen returned material for all 18 unknowns across the two searches. The translations were supplied separately. |
| [100 sessions per client](MemoryCitations.md) | All 291 numbered updates across the CLI and two MCP versions reconstructed the paired full responses exactly. Numbered updates transferred 93.1–93.3% fewer evidence tokens than classic full briefings using the Qwen vocabulary. | Clients retained prior lines and restarted after two access changes. A provider may still receive the complete prompt. No generated answers were graded. |
| [100,000 real vectors](MemoryEngine.md#nearest-neighbor-fidelity) | Approximate search recovered 96.09% of exact top-ten neighbors over 64 queries using Apple sentence embeddings. | This tests numerical agreement. A nearby passage can be irrelevant. |
| [One million real vectors](MemoryEngine.md#a-million-sentence-embeddings) | Recovered 593/640 exact top-ten neighbors across 64 English queries. All returned cosines matched within 0.00001. | The 95th percentile reached 5.58 s during builds. The [packaged library](MemorySweep.md#library-in-the-local-disk-image) took 2.51 s on its first lookup and about 21–22 ms at the 95th percentile on passes two and three. This is a single synthetic field and project. |
| [One million records](MemoryEvaluation.md#per-project-totals-and-larger-workspaces) | An earlier engine indexed 2,120,000 relationships in 7,279 s with 1,700 MiB peak resident memory. The first read took 944 ms. Warm medians ranged from 22 to 58 ms. One edit took 61.34 s. | Embeddings were off, the OS cache could be warm and this predates the compaction changes. |
| [Second million-record run](MemoryEvaluation.md#a-second-million-source-run) | Indexing took 6,684 s, the first briefing 868 ms and one edit 4.081 s. Warm medians ranged from 9.63 to 23.91 ms. | Peak resident memory rose to 2,748 MiB. Embeddings were off. Separate random IDs and a mixed development build limit comparisons. |
| [50,000 records after compaction changes](MemoryCompaction.md#upgrading-one-workspace-in-place) | On the same workspace, median synchronization after an edit fell from 982–999.5 ms to 105.5 ms. | The first upgrade still took about a second. Larger workspaces need their own measurements. |

The 500, 2,000 and 8,000 token budgets assume three UTF-8 bytes per token. In the repeated-session study a compact classic response exceeded its budget by 134 Qwen tokens. Use a hard [byte cap](MemoryCitations.md) where needed. Tight caps can lose useful evidence. The history baseline counts titles and distinct indexed passage locations in scope. Provider accounting can include instructions, history, tool definitions and output.

## Remaining experiments

- Test when a second translation is worth the extra retrieval cost on new projects. Measure whether workers decline unsupported answers when a nearby passage describes another subject.
- Measure indexing and edits with real embeddings on large mixed workspaces. Match source count, model, vector coverage and hardware.
- Repeat [packaged helper checks](PackagedQwen.md) with additional languages on other Macs. Test live provider accounting only with permission and a budget.

For design rationale see the [architecture comparison](research/memory-architecture.md), [engine experiments](research/rust-memory.md), [session memory research](research/session-memory.md) and [visualization study](research/memory-atlas.md).
