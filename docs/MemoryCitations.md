# Short citations for agent briefings

A full citation repeats a relationship ID, a source record ID and a location on every line. Use **numbered citations** to leave those identifiers on this Mac. The briefing keeps the claim, trust, category, source kind, conflict flag, reviewed firsthand count and any selected quote. Ask Daymark for a particular source when you need to check it.

## Ask and verify

```sh
"$DM" memory session_start --query "Which paper?" --project "$PROJECT_ID" --numbered true --budget 500
"$DM" memory evidence --receipt "$RECEIPT_ID" --position 2
"$DM" memory retrieve --query "Which paper?" --numbered true --bytes 900
```

Use the [Memory preset](MemoryTools.md) with the corresponding fields on MCP. The response keeps a UUID in `receipt`. In a numbered context the line's `id` is a one-based decimal string, such as `"2"`. Keep this number with **its own receipt**. Pass the number as an integer to `position`. Never treat a short number as a stable claim ID or copy it between sessions.

The citation lookup returns the full triple, conflict state and paged evidence. The source locations and identifiers are available here. The original position must still refer to the very same current relationship, evidence and review state in the permitted scope. Deleted sources leave a gap. A changed conflict, correction or withdrawal requires checking the session again. The Mac app keeps the same numbers in Agent history. Choose a numbered row to see the evidence.

A classic receipt can also resolve by its original position. To fetch by relationship ID instead, supply `fact` and optionally `revision`. The two lookup modes cannot be combined.

## Check a proposed answer

To check a claim locally, call `daymark_memory_evidence` again with the same `project`, `receipt`, `position` and three extra strings. Pass the original `question`, one proposed `claim` and a continuous `quote` from the first evidence item on the page. Use `offset` to choose a different item at the same position. A date or identifier can look similar but refer to a different target.

For example, suppose position 2 really contains the following sentence. The CLI accepts JSON on standard input. Substitute the project and receipt returned for this search.

```sh
"$DM" memory evidence --json - <<INPUT
{
  "project": "$PROJECT_ID",
  "receipt": "$RECEIPT_ID",
  "position": 2,
  "limit": 1,
  "question": "When does the workshop open?",
  "claim": "The workshop opens at 15:00.",
  "quote": "The workshop opens at 14:00."
}
INPUT
```

The extra `check` object contains the zero-based offset, a state, hard issues, cautions and a normalized word-match flag. The invented time should produce `blocked`. Run the check on each link of a multi-source answer and read the surrounding text.

| State | Agent action |
| --- | --- |
| `blocked` | Drop that claim. Inspect the reason and recheck the original source. |
| `disputed` | Describe the dispute. Compare the other account before resolving it. |
| `needsReview` | Verify that the passage actually answers the question, including the subject, role, time and unit. Keep inferences tentative. |

The direct flag means the normalized words of the claim appear in sequence in the quoted text and the checks found no issues or cautions. A matching phrase can still miss the question. There is no automatic approval or model request. These fields work only with a current receipt and position, within the saved tool scope. Stale sources and mismatched projects fail. This call does not save the proposed answer. Keep real personal text out of command-line arguments and shell history. The [handoff helper](AgentSkills.md) also accepts the proposed check over standard input.

## Place a hard limit on the context

`budget` is the existing estimate of three UTF-8 bytes per token. The optional `bytes` argument accepts 1 through 24,000. It imposes an independent limit on the entire assembled evidence text including its header and line separators. Daymark shortens excerpts at existing boundaries and skips lines that do not fit. A limit smaller than any complete line plus the header yields an empty context. Wire framing, other response fields, prompts and provider wrappers are outside the limit.

The same number of bytes can require different token counts. For a strict model-token limit, tokenize the complete outgoing prompt with the destination's tokenizer before sending. Narrowing the byte limit can remove relevant results. Inspect the selected claims before relying on them.

## Reuse after a change in rank

Use [the reference reader](../scripts/memory/reassemble.py) when sending `reuse`. Send `numbered` and any `bytes` limit again on the new request. The usual [order and checksum protocol](MemoryTools.md#reuse-exact-lines-while-asking-a-new-question) applies with one change. If a reused numbered line moves, change its top-level `id` to the new one-based position as a decimal string. No other byte can change. The reader checks for exactly one unescaped field between commas and leaves strings inside claims and quotes alone. If a number, line, receipt or final digest fails validation, discard the working copy and request a full briefing. Classic lines stay byte-identical.

The server compares versions and conflicts and verifies the hash of the freshly rendered line with its previous position substituted. It sends fresh text for changed evidence and when switching between classic and short formats. `memory changes` still supplies full claim references for corrections.

## What the tokenizer counted

[The 100-session scenario](MemoryHandoffs.md) now has an optional paired measurement. Each transport runs all five variants against its own temporary museum workspace. The counter uses the verified vocabulary from Qwen3 Embedding 0.6B Q8_0 with llama.cpp b13265, no inference, no inserted special tokens and no interpretation of control strings.

| Client | Classic full | Classic updates | Numbered full | Numbered updates | Numbered with byte cap |
| --- | ---: | ---: | ---: | ---: | ---: |
| CLI | 131,482 | 20,642 | 56,746 | 8,935 | 47,782 |
| MCP 2025-11-25 | 131,221 | 21,323 | 56,949 | 9,084 | 47,841 |
| MCP 2026-07-28 | 131,578 | 20,464 | 56,940 | 8,848 | 47,802 |

These are **literal evidence tokens transferred** across 100 successful replies. Update totals include the first full briefing and two full restarts after permission changes. Numbered updates used 93.1–93.3% fewer evidence tokens than classic full briefings in this overlapping workload. Reconstructing the entire context before submitting a model request can still incur the full input cost. No generative model ran.

| Client | Classic full | Classic updates | Numbered full | Numbered updates | Numbered with byte cap |
| --- | ---: | ---: | ---: | ---: | ---: |
| CLI | 144,643 | 44,356 | 70,477 | 33,044 | 61,403 |
| MCP 2025-11-25 | 144,387 | 45,000 | 70,630 | 33,150 | 61,495 |
| MCP 2026-07-28 | 144,736 | 44,210 | 70,614 | 32,910 | 61,443 |

The second table counts the compact serialized **structured result**, including metadata. Requests, transport framing, the repeated MCP text envelope and deliberate expiration errors are omitted. The two datasets cover one repeated English task. They cannot predict bills or the results of other tokenizers, languages or traffic patterns.

Each full numbered run retained all 1,110 original selections in order with identical claim, quote, category, trust, conflict and corroboration fields, returning 1,144–1,145 selections in total. All 97 continuation replies on each client reconstructed their paired numbered full replies exactly. For the final column, a budget of 500 or 2,000 was paired with a hard limit of 500 or 2,000 bytes respectively. This kept 961–963 selections. That comparison illustrates the recall cost of a tight byte limit.

Each classic full run exceeded the estimate's chosen budget on all 11 compact requests. The largest overrun was 134 tokens. None of these numbered runs crossed the chosen token budget in this study. This observation is specific to the data and vocabulary. It provides no general token guarantee.

## Reproduce

On Apple silicon, prepare the [optional native helper build inputs](research/local-qwen.md) and a local, verified copy of the specified GGUF. Run `scripts/memory/token-counts.sh "$QWEN_GGUF"`. The script requires cached llama.cpp inputs. The Python driver verifies the size and SHA-256 of the opened file before passing that descriptor to a vocabulary-only reader. In the printed results, `vocabulary` counts evidence and `payload` counts the compact structured result. UUIDs and recency ties vary across runs. The fixtures and counter use local processes. No production account or data is needed.
