# What a new session needs to know

Reviewed 15 December 2026. A project handoff and a research survey pose different questions. A person returning to a project needs a handful of current, verifiable facts that explain what to try next. A research survey needs coverage across a whole collection. This distinction controls the unit of indexing, the choice of ranking algorithm and how to measure success.

## What we learned from other systems

### NVIDIA Context Aware RAG

The [architecture](https://nvidia.github.io/context-aware-rag/overview/architecture.html) separates ingestion, retrieval functions, database tools and model clients. A graph-backed function can use Cypher while a vector-backed function queries a document index. The [repository](https://github.com/NVIDIA/context-aware-rag) also addresses long video and multi-service deployment. We found no directly comparable personal-workspace benchmark in the materials reviewed. Those functions have different evidence units and runtime assumptions. The [Apache 2.0 license](https://github.com/NVIDIA/context-aware-rag/blob/main/LICENSE) covers the project, with [third-party notices](https://github.com/NVIDIA/context-aware-rag/blob/main/LICENSE.3rdparty) to check separately.

Daymark puts the same boundaries inside the Mac app. A provider authorizes each record, a projection emits sourced relationships, Rust searches those relationships and a separate step assembles a briefing. Starting a graph service or signing into a provider is unnecessary for an offline keyword search.

### Graphify and Consilience

[Graphify v8](https://github.com/Graphify-Labs/graphify/blob/v8/README.md) records whether an edge was directly extracted or inferred. Its question interface can retrieve a subgraph. Clustering may use Leiden or fall back to Louvain, which can change group membership and require fresh labels. The project reports 0.497 recall at ten and 45.3% answer accuracy across its 300-case LOCOMO sample. Higher evidence recall did not give the best answer accuracy in that comparison. Its [benchmark details](https://github.com/Graphify-Labs/graphify/blob/v8/BENCHMARKS.md) describe the evaluation setup. The [notice](https://github.com/Graphify-Labs/graphify/blob/v8/NOTICE) addresses Apache 2.0 and earlier MIT contributions.

Daymark stores authorship, method and human review separately. A confirmed model proposal keeps its original extraction method. A vector neighbor is a search result. It cannot establish a relationship. A computed group can change without changing the stored claim.

[Consilience](https://consilience.md/product) exposes file analysis history, source evidence, decisions and revision review. Its public product description provides a useful model for reviewing changed documents. It does not establish a reproducible extraction implementation, accuracy figure or code reuse license. Treat it as a product reference under its [service terms](https://consilience.md/terms). Daymark imports reviewed copies and verifies content digests at import time. Later edits to originals require a replacement import. This avoids retaining permission to crawl a folder indefinitely.

### Microsoft GraphRAG

The [MIT-licensed implementation](https://github.com/microsoft/graphrag) supports multiple [indexing methods](https://microsoft.github.io/graphrag/index/methods/). [Local search](https://microsoft.github.io/graphrag/query/local_search/) uses entity matches to collect associated passages, relationships and reports. [Global search](https://microsoft.github.io/graphrag/query/global_search/) processes generated community reports in parallel and combines their answers. [DRIFT](https://microsoft.github.io/graphrag/query/drift_search/) starts with a broader community view, then refines follow-up questions through local retrieval.

The [GraphRAG paper](https://arxiv.org/html/2404.16130v2) reports roughly 72–83% pairwise wins for comprehensiveness on its podcast dataset for global approaches versus the vector baseline. The test used 125 comparison questions per dataset and repeated model judgments. That measures judged breadth of answers over large corpora. It says little about whether a single superseded project decision should appear in a 500-token briefing.

For Daymark, a generated report would need transitive evidence tracking and invalidation whenever a diary grant, source version or project boundary changes. The implementation uses bounded local expansion and readable evidence for handoffs. It makes no claim to implement global map-reduce answering. An experiment with summaries would need a tested invalidation strategy and a separate coverage evaluation.

### Graphiti and Zep

[Graphiti](https://github.com/getzep/graphiti) is Apache 2.0. Its [edge types](https://github.com/getzep/graphiti/blob/main/graphiti_core/edges.py) distinguish when a statement applies in the world from timestamps recording the system's knowledge. [Resolution code](https://github.com/getzep/graphiti/blob/main/graphiti_core/utils/maintenance/edge_operations.py) can end an old relationship at the start of its successor. Its [search layer](https://github.com/getzep/graphiti/blob/main/graphiti_core/search/search.py) combines lexical, similarity and traversal signals with configurable reranking.

The [Zep paper](https://arxiv.org/html/2501.13956v1) reports GPT-4o LongMemEval scores of 71.2% with Zep and 60.2% with full context. Reported input sizes were about 1,600 and 115,000 tokens respectively. Some question types regressed. On the narrower deep memory retrieval test, the full-conversation baseline was already at 94.4%, close to Zep's 94.8%. Neither benchmark predicts performance on Korean code, task metadata or human-reviewed corrections.

Daymark keeps source versions, observation times, validity intervals and replacement links. It retains explicit corrections and historical records while authorized. Revocation or deletion can make old evidence unavailable. A receipt must omit that passage instead of substituting today's words into an earlier briefing. Complete historical reconstruction of arbitrary old workspace states would conflict with this deletion behavior.

## How the decisions fit together

| Decision | Evidence to check |
| --- | --- |
| Lexical retrieval, vector index, bounded propagation and rank fusion | [Rust alternatives and retrieval studies](rust-memory.md) compare graph traversal, graph and vector stores, HippoRAG and LightRAG. The [engine guide](../MemoryEngine.md) separates graph-scale measurements from vector recall. |
| Model and language selection | [Embedding research](embeddings.md) and [setup](../Embeddings.md) distinguish same-language Apple assets from multilingual E5 and Qwen3. Record the model revision and template before comparing scores. |
| Human correction | A mistaken deadline can be rejected, superseded or explicitly forgotten. A changed source must be checked again. Keep original quotes visible during review. |
| Briefing evaluation | Run scripts/memory/study.sh with the same held-out source pairs for each method. Record first-result accuracy, recall at three, quote provenance, duration, response length and the earlier Recall baseline. Investigate cases where evidence retrieval succeeds but the model still makes a bad recommendation separately. |

The license notes above describe reference projects only. Check the exact upstream revision and any weights separately before redistribution. Daymark packages its own Swift and Rust code with the dependencies recorded in the [Rust notices](../../MemoryEngine/THIRD_PARTY.txt).
