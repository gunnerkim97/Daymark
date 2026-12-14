# When compact MCP discovery helps

Use `--compact` when a client can choose from a [read-only preset](MCP.md) and usually needs only a few operations. If you already know the exact tools the client needs, pin them with `--tools`. That also narrows access. A client that needs most schemas or values fewer round trips can use the ordinary preset.

## Two connected reads

A client listed projects, then used the returned project ID to fetch 20 ready tasks with Korean and English titles. The three configurations returned identical project and task data. Each listed its available tools once.

| Configuration | Catalog | Schema lookups | Read requests | Read results | Total tokens | Round trips |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Planner | 2,846 | 0 | 62 | 4,122 | 7,030 | 3 |
| Compact Planner | 184 | 389 | 78 | 4,122 | 4,773 | 5 |
| Only project and task lists | 396 | 0 | 62 | 4,122 | 4,580 | 3 |

Compact Planner saved 2,257 tokens in this example and needed two extra requests to fetch schemas by name. Pinning `--tools daymark_project_list,daymark_task_list` saved another 193 tokens and avoided those requests. All three carried the full 4,122 tokens of results.

## What gets sent

The default read catalog contained 139 tools and took 26,247 tokens. Each compact preset advertised just `daymark_find` and `daymark_read` in 184 tokens. The ordinary and compact forms of each preset exposed the same underlying operations. These counts separate the tool list from server instructions and the exchange needed to look up one exact name.

| Preset | Tools | Ordinary list | Ordinary instructions | Compact instructions | Lookup request | Lookup result |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Planner | 12 | 2,846 | 56 | 89 | 16 | 243 |
| Research | 11 | 1,765 | 56 | 89 | 16 | 146 |
| Monitor | 8 | 2,025 | 56 | 89 | 16 | 142 |
| Memory | 16 | 3,822 | 77 | 108 | 16 | 107 |

The next table counts one listing, discovery when needed, and one read returning an empty list. Each read result cost eight tokens. This holds the amount of workspace content constant. With the broader default catalog the same reads took 26,269–26,270 tokens including discovery.

| Read | Ordinary preset | Compact by name | Compact by keyword | Compact by browsing | Only this tool |
| --- | ---: | ---: | ---: | ---: | ---: |
| `daymark_task_list` | 2,868 | 473 | 694 | 815 | 286 |
| `daymark_note_list` | 1,788 | 377 | 583 | 587 | 190 |
| `daymark_worker_list` | 2,047 | 372 | 444 | 579 | 185 |
| `daymark_memory_entity` | 3,845 | 338 | 428 | 588 | 151 |

- Direct calls needed two round trips including `tools/list`. Compact discovery by exact name needed three.
- Searching for `task`, `note`, `worker` or `entity` returned multiple matches. A search followed by an exact lookup and read took four trips including the listing. A unique match already includes its schema.
- Browsing from the first page took four trips, or five for the task list on page two. Each page showed at most eight matches.

## Repeated use

A compact read added eight request tokens. For ten identical reads with a single listing, the measured messages give these projections.

| Preset | Direct, 11 trips | One lookup, 12 trips | Lookup each time, 21 trips |
| --- | ---: | ---: | ---: |
| Planner | 3,066 | 743 | 3,074 |
| Research | 1,995 | 656 | 2,114 |
| Monitor | 2,245 | 642 | 2,064 |
| Memory | 4,052 | 617 | 1,724 |

Use a schema already available in the current conversation when the tool selection is unchanged. Asking for all schemas individually added 158–165 tokens over the ordinary list before any reads. A client that already filters tools or omits the catalog from its model context can see much smaller savings. An extra lookup may also require another model turn.

## Reproduce and interpret

On Apple silicon, prepare the [cached native inputs](research/local-qwen.md) and local Qwen3 Embedding 0.6B Q8_0 GGUF used by the [citation study](MemoryCitations.md). From the repository root run `scripts/memory/token-counts.sh --compact "$QWEN_GGUF"`. The [driver](../scripts/memory/compact_counts.py) runs temporary workspaces through MCP 2025-11-25 and 2026-07-28. It checks all 47 returned schemas against their direct definitions and verifies matching results and counts across protocols.

The counter uses llama.cpp b13265 and the verified Qwen vocabulary, without inference or special tokens. It tokenizes each `tools` array including annotations, each `{name, arguments}` request and each `structuredContent` response once as compact, sorted UTF-8 JSON. The printed `definitions` value also measures the list with just name, description and input schema. Server `instructions` are measured separately as plain text. Totals and round trips exclude negotiation. Totals also exclude instructions, JSON-RPC framing, duplicate text responses and provider-specific wrappers.

These are vocabulary counts for this fixture. Clients may resend earlier context, cache prompts or format tools differently. Model latency and billing depend on the client and provider.
