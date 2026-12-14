# Cross-session memory in Daymark

Study date 15 December 2026, Seoul. See [the usage guide](../AgentMemory.md) for consent, the CLI and the storage model.

## What transferred from other systems

### Mem0

The [Mem0 Python implementation](https://github.com/mem0ai/mem0/blob/main/mem0/memory/main.py) scopes new memories to a user, agent or run. Its write path can infer facts from messages or embed supplied content directly. Retrieval validates identity filters, searches the vector store and supports an optional reranker. The [hosted graph feature](https://docs.mem0.ai/platform/features/graph-memory) links memories through shared entities and changes the ranking of matches. A shared name can suggest a connection without establishing a particular relationship.

Daymark borrows explicit scope and a short selection step. Each displayed claim retains its own direction, supporting revision and evidence. An authorized project bounds candidate search, graph traversal and the final dispatch check. A guessed connection cannot become a confirmed claim through retrieval alone.

The [Mem0 paper](https://arxiv.org/abs/2504.19413) reports 91% lower p95 latency and over 90% lower token cost relative to a full-context comparison. Those author-reported results depend on conversation QA, prompt design, models and evaluation setup. They give no estimate of performance for a Mac workspace with independent permissions.

### Letta

[MemGPT](https://arxiv.org/abs/2310.08560) proposed managing a limited context window with external memory. The earlier Letta server made that distinction tangible. [Version 0.16.5 enforces character limits on blocks](https://github.com/letta-ai/letta/blob/0.16.5/letta/schemas/block.py). The [V1 block guide](https://docs.letta.com/v1-sdk/memory/memory-blocks) describes shared, persistent context, while [archival memory](https://docs.letta.com/v1-sdk/memory/archival-memory) supports deliberate storage and retrieval separately from conversation search.

The [upstream repository](https://github.com/letta-ai/letta) now identifies V1 as retired and points to [Letta Code](https://github.com/letta-ai/letta-code). Current [MemFS](https://docs.letta.com/concepts/memfs) projects Git-backed Markdown into an agent’s working environment. Root blocks stay in the prompt. Indexed directories can be explored on demand through file tools. Vector and hybrid retrieval require separate setup.

Daymark uses a bounded opening brief and references to further evidence. Ordinary agent requests get a self-contained message. Separately authorized tools can resolve citations. Restricted coding sessions need no access to the workspace database or a persistent checkout of personal notes. This also avoids exposing filenames as unreviewed hints.

[Letta’s filesystem experiment](https://www.letta.com/blog/benchmarking-ai-agent-memory/) reports 74% LoCoMo accuracy with a file-based agent using GPT-4o mini. It illustrates how much an agent’s tools and prompts can influence long-conversation QA. Such a test does not measure the side effects of changing an earlier decision, withdrawing permission or resuming a project after dozens of intervening tasks.

### Cognee

Cognee’s current [remember](https://docs.cognee.ai/core-concepts/main-operations/remember) path distinguishes permanent graph ingestion from a session cache. [Recall](https://docs.cognee.ai/core-concepts/main-operations/recall) routes queries across retrievers with hybrid graph completion as a fallback. The [improvement pipeline](https://github.com/topoteretes/cognee/blob/main/cognee/api/v1/improve/improve.py) can bring session material into durable knowledge and review conflicts. The [public API](https://github.com/topoteretes/cognee/blob/main/cognee/api/v1/recall/recall.py) exposes this routing separately from ingestion.

Daymark keeps the distinction between a temporary exchange and durable knowledge. A person chooses a specific outcome and can edit the relationship, category and citation. A second review governs whether the claim is confirmed. A failed run can therefore supply an explanation without converting its entire output into trusted memory.

[Cognee’s BEAM report](https://www.cognee.ai/research-and-evaluation-results) evaluates long dialogues with evidence scattered across turns. This is a useful test pattern. Its aggregate QA scores depend on the answering system and are not comparable to the retrieval-only precision and recall below.

The source repositories for [Mem0](https://github.com/mem0ai/mem0), [Letta Code](https://github.com/letta-ai/letta-code/blob/main/LICENSE) and [Cognee](https://github.com/topoteretes/cognee) identify Apache 2.0 licensing. No code or service from those projects is bundled with this integration. Provider terms and model weights require separate review.

## Implementation

1. `AgentService.memoryOptions` checks active modules and task membership. The desktop binds a project grant to the profile ID, its encoded settings, its saved row sequence, the policy fingerprint and a unique grant generation. Editing and reverting a connection or revoking and granting it again cannot revive a queued authorization.
2. `sessionReview` calls the same ordinary request builder used by the fixed-payload path. It captures source revisions for uncut attachments. Only the beginning of the user’s request enters the retrieval query, capped below 4,096 UTF-8 bytes. Preview disables server queries and receipt logging. Local embeddings can participate when already available. Task membership resolves before model work. A scoped request checks vector availability in that project alone.
3. Rust supplies scoped retrieval candidates. Swift removes unreviewed proposals, speculative associations and single-source copies of fully attached task, note or prior answer text. A clipped attachment, changed version or independently corroborated relationship remains eligible. Prerequisites and linked titles absent from the ordinary message stay available.
4. Project history can recover decisions, preferences, failed attempts, methods and future intentions. A broader request above the compact budget can add one confirmed prerequisite and one confirmed completion from the latest 256 project facts. A low score leaves stronger topical matches ahead. An exact multiword answer value or full claim skips these general additions. Project and subject names still invite project context.
5. The budget counts rendered JSON evidence, including the data boundary, at one estimated token per three UTF-8 bytes rounded up. Unchecking a claim narrows the existing selection. It never pulls in unreviewed replacements. A SHA-256 hash protects each rendered line, including the trust label. The existing request digest covers the complete logical message and connection.
6. Before transport, Daymark reconstructs the selection from currently authorized facts. It checks the grant, active dates, conflict flags, source revisions and request digest after any credential lookup. It reads the catalog before entering the short workspace write transaction and verifies the source scan again inside that transaction. Terminal or cancelled runs discard the queued selection. The inspector omits changed lines.
7. The handoff editor derives optional suggestions from authorized output or summary passages. The chosen quote is revalidated on save. Saving creates a model-origin proposal. A later user confirmation can make it eligible for the next briefing. The original run ID preserves provenance even for a manually written outcome.

## Provider and protocol boundaries

The same reviewed message enters each existing transport. [Codex exec](https://learn.chatgpt.com/docs/developer-commands?surface=cli) accepts stdin and can emit JSON events. [Claude Code](https://code.claude.com/docs/en/cli-reference) supports noninteractive print mode and streamed JSON. [Gemini CLI](https://geminicli.com/docs/cli/headless/) runs headlessly with noninteractive input. Daymark’s Gemini adapter escapes `@` before transport to avoid file references. An external CLI controls account selection and may apply its own formatting. The preview describes what Daymark supplies.

The [MCP tool guidance](https://modelcontextprotocol.io/specification/2025-11-25/server/tools) informs the separate read and model permissions. Daymark checks the tools actually exposed by each server, then checks current workspace access again on each call. An agent-only custom tool list cannot regain memory through `agent_preview`. A digest can detect changed content, while user confirmation still depends on the client.

Use `review` and `prepare` without a session for a precomposed payload. A new ordinary entry point should use `sessionReview` only after showing the destination and collecting scope approval. Extend `AgentMemoryTests` with a stale authorization case and a byte-for-byte transport check. Register a new source through Memory’s projection and revision gates before enabling it for retrieval.

## A hundredth session

Run [`scripts/benchmark-agent-memory.sh`](../../scripts/benchmark-agent-memory.sh) from a checkout with the Swift and Rust build tools. The [fixture](../../scripts/memory/SessionRevisit.swift) uses a temporary workspace, in-process previews and the release Rust library. Embeddings are off. No assistant is launched and no account, API key or personal workspace is needed.

The first request on a new book project found zero outcomes. For sessions 1–99 the fixture wrote synthetic completed runs, proposed one edited outcome for each and simulated a human confirmation. Seven outcomes covered the print requirement, production decision, failed test, preference, method, completed trial and next step. The other 92 concerned archive boxes. A neighboring project with a similar decision and a pending proposal on the same project tested scope and review state. A private marker appeared only in the stored transcripts.

For session 100 a fresh connection reopened the database. A broad English handoff and a broad Korean handoff had the same seven expected outcomes. A third query, “warm uncoated cover stock”, had one expected answer. Lexical Recall received 99 notes with exactly the same outcome text and the same project restriction. Only Memory received structured relationships and categories. The lexical baseline found no broad matches in either language and one correct literal match. Precision is undefined for an empty result.

### Retrieval results

Before tuning, project history could recover five of the seven kinds. The extra history rules address the missing constraint and completion. The literal guard skips unrelated project history when the full requested value is already present.

| Request | Estimated budget | Relevant / returned before | Relevant / returned after | Recall after | Tokens before | Tokens after |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Broad handoff, each language | 500 | 4 / 4 | 4 / 4 | 4 / 7 | 450 | 450 |
| Broad handoff, each language | 2,000 or 8,000 | 5 / 5 | 7 / 7 | 7 / 7 | 551 | 736 |
| Literal value | 500 | 1 / 4 | 1 / 1 | 1 / 1 | 450 | 157 |
| Literal value | 2,000 or 8,000 | 1 / 5 | 1 / 1 | 1 / 1 | 551 | 157 |

Every selected quote and fact revision was checked against the original outcome and the evidence lookup. All 39 checks per run passed across three repetitions. No cross-project content, unconfirmed claim or private transcript marker entered a session. The historical prompts and replies together occupied 29,457 UTF-8 bytes, estimated at 9,819 tokens. At 736 tokens the complete handoff used 92.5% less context than replaying all of that history. A replay is a hypothetical baseline. The ordinary conversation path already caps history at four exchanges. Input estimates exclude the user’s request and provider overhead.

A separate release project tested the same adjustment on different predicates. “Prepare tomorrow’s handover.” originally missed both the SDK requirement and the completed rollback verification. It then retrieved both at 226 estimated tokens. “SDK 5.2” kept the one relevant result at 139 tokens. A denied completion, unconfirmed requirement and near-duplicate records in another project stayed out of both previews.

### Choosing a lookup

A brief fragment is ambiguous. Search can be narrower than a session in that case. The following comparison uses the same indexed book project. Search uses the 500-token default. The agent preview has a 2,000-token ceiling and also validates the task, connection, permissions and message.

| Query | Mode | Results | Pending among them | Estimated evidence tokens | Median time (ms) |
| --- | --- | ---: | ---: | ---: | ---: |
| warm uncoated cover stock | Search | 2 | 1 | 230 | 4.09 |
| warm uncoated cover stock | Search, zero hops | 1 | 0 | 157 | 3.58 |
| warm uncoated cover stock | Agent preview | 1 | 0 | 157 | 4.82 |
| warm uncoated | Search | 2 | 1 | 230 | 4.17 |
| warm uncoated | Search, zero hops | 1 | 0 | 157 | 3.52 |
| warm uncoated | Agent preview | 7 | 0 | 736 | 5.97 |

For a narrow fragment try `memory search --hops 0`. This disables graph expansion. Search results include review labels and can contain proposals. A session excludes proposals and can supply additional history, particularly for project, person and subject names. Direct graph matches may still appear for a complete value. Search returns ranked records. The estimate measures the evidence those records would occupy in a brief, excluding CLI formatting. Each timing is the median across three runs of ten warm calls with receipt writes off.

### Latency and limits

| Budget | First preview (ms) | Warm p50 (ms) | Warm p95 (ms) |
| ---: | ---: | ---: | ---: |
| 500 | 107.69 | 6.00 | 7.26 |
| 2,000 | 96.70 | 6.68 | 7.35 |
| 8,000 | 102.11 | 5.97 | 7.36 |

These are medians of three separate processes on Apple silicon using Swift 6.3.2 in a debug build. The first preview includes catalog reconstruction after reconfiguring the budget. Each warm distribution contains 30 calls, ten per query. Percentiles use nearest rank. Peak resident memory of the entire process was 19 MiB in all three runs. Other work on the same Mac can change the timing.

This small deterministic experiment measures retrieval and provenance. It uses scripted confirmations, a repetitive set of distractors and a simple predicate list. The two languages can reach the same results through common project history alone. Different paraphrases, crowded projects, older constraints beyond the look-back window and model-generated answers need separate evaluation. The test makes no claim about translation, extraction accuracy, provider billing or a model’s ability to use the retrieved evidence.

## Verification boundaries

[Swift tests](../../Tests/DaymarkCoreTests/AgentMemoryTests.swift) use recording transports and synthetic credentials. They exercise all transport families, late revocation, project changes, stale sources, partial attachment coverage, vector availability in neighboring projects, empty and narrowed briefings, hidden modules, the seven outcome classes and receipt changes after review. [CLI tests](../../Tests/CLI/agent_memory.py) use an isolated local recorder. Separate client processes read the receipt and verify the exact UTF-8 line hashes after dispatch. Both supported MCP protocols exercise restricted servers and revoked tool grants. [Native checks](../../Sources/Daymark/Modules/AgentMemoryChecks.swift) exercise consent, keyboard approval, exclusion and a handoff in an invisible temporary window. They stop before any model dispatch.
