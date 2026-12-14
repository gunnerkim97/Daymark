# Reusing evidence in a returning session

For measurements with the Qwen vocabulary, numbered citations and a hard byte limit, see [Short citations](MemoryCitations.md#what-the-tokenizer-counted). The original experiment below used classic citations and estimates.

A returning client sometimes already has most of its next briefing. Daymark can rank current evidence again, withhold duplicate passages and specify the exact order for reassembly. [Client instructions](MemoryTools.md#reuse-exact-lines-while-asking-a-new-question) and [a working Python reader](../scripts/memory/reassemble.py) accompany the protocol.

## What the test measures

The [100-session workload](../Tests/CLI/memory_handoffs.py) creates a temporary museum project scenario for each client. It uses synthetic Library notes and offline text retrieval. Every fourth session edits a material requirement. Every tenth session adds an opening visit. Every seventh request changes the wording, and every ninth reduces the budget from 2,000 to 500. Sessions 31 and 64 revoke access to another note. A private diary entry and a separately excluded record are never eligible.

Every step asks for an independent full briefing. On the first step, the client starts from that response. On the two permission changes, the client checks that its old receipt fails, drops its cache and starts again. For the other 97 steps, a Python reader reconstructs the working set from positive positions and fresh JSON lines. It checks the SHA-256 digest before comparing the result byte for byte with the new full request. It also checks that withdrawn and restricted text is absent. This test uses an in-memory client cache and gives no other process access to those lines.

## Observed on Apple silicon

| Client | Exact reconstructions | Receipts invalidated | Replies with no new text | Fresh lines | Reused lines | Previous lines dropped |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| CLI | 97 / 97 | 2 / 2 | 46 | 164 | 946 | 135 |
| MCP 2025-11-25 | 97 / 97 | 2 / 2 | 47 | 155 | 955 | 126 |
| MCP 2026-07-28 | 97 / 97 | 2 / 2 | 47 | 164 | 946 | 135 |

| Client | Full evidence, est. tokens | Incremental evidence, est. tokens | Full response bytes | Incremental response bytes |
| --- | ---: | ---: | ---: | ---: |
| CLI | 102,190 | 17,200 | 354,455 | 94,305 |
| MCP 2025-11-25 | 102,077 | 16,399 | 354,061 | 91,608 |
| MCP 2026-07-28 | 102,194 | 17,177 | 354,435 | 94,202 |

Each column includes the full response on the first request and after each policy change. Response size counts the compact UTF-8 JSON encoding of the successful structured result, including ordering and digests. It omits request bytes, transport framing, the duplicated MCP text envelope and error messages from the two deliberately expired requests. Fresh and dropped line counts describe successful responses. Clearing the whole cache after revocation happens separately.

The token estimate rounds each context up at three UTF-8 bytes per token. Calculations cover evidence text only. A stateless model can still be billed for the entire reconstructed prompt. No provider ran during this study. An application that sends the full reconstructed context every time saves transfer between Daymark and its client, without reducing the context sent to the model.

The three runs used separate databases. UUIDs and recency ties can change which similarly ranked note fits. Every comparison uses a full query on the same database immediately before its incremental query. These repeated questions have substantial overlap. For a new topic or a few tiny lines, the extra protocol fields can cost more than a fresh briefing. This study measures reuse and reconstruction. [Retrieval quality and citation checks](MemoryEvaluation.md) use separate workloads.

## Run it again

```sh
scripts/memory-library.sh
swift build --product daymarkctl -j 2
python3 -B Tests/CLI/memory_handoffs.py "$(swift build --show-bin-path)/daymarkctl"
```

Each run prints aggregate counts after the assertions pass. The local Swift tests in [MemoryContinuationTests.swift](../Tests/DaymarkCoreTests/MemoryContinuationTests.swift) also exercise stale claims, changed review labels, conflicts, project mismatch, Korean text, partial budgets, caller errors, reordering and a second connection.

Run `scripts/check-memory-reuse.sh` to check the desktop preview, updated counts, reusable rows and the link from Agent history to the exact receipt. The fixture includes a narrow dark appearance and a bilingual claim. No real agent credentials are involved.
