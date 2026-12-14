# Memory that helps finish a task

Research and design recommendations for the Mac client and its agent tools. The examples below describe acceptance criteria. Check the release documentation for shipped features.

## Start with a question

“What did we decide about the launch date?” A useful answer opens the decision, names the source, shows which plan it replaced and offers a way to schedule the next action. Someone returning tomorrow should be able to start at that task and follow the same links back.

| Evidence | Design recommendation |
| --- | --- |
| [NVIDIA Context Aware RAG](https://github.com/NVIDIA/context-aware-rag) separates [ingestion, retrieval, storage and model calls](https://nvidia.github.io/context-aware-rag/overview/architecture.html). Its example deployment runs several services. | Keep those boundaries in Swift. Local capture, search and traversal should work offline without a model, graph database server or container runtime. |
| [Graphify](https://github.com/Graphify-Labs/graphify) distinguishes edges found in source material from those derived by its analysis. | Show why two records appear together. An explicit link can say “Cited by launch plan.” A suggestion can say “Also tagged launch.” Keep suggestions out of the confirmed link count. |
| [Consilience](https://consilience.md/product) tracks decisions and revisions alongside evidence. Its [desktop data policy](https://consilience.md/privacy) distinguishes authored notes from rebuildable indexes. | Preserve original text, source URLs, authorship, timestamps and accepted links in a portable export. Let a user correct or supersede a decision without losing the evidence. Regenerate indexes separately. |
| Obsidian gives each note [backlinks](https://obsidian.md/help/plugins/backlinks) and a [local graph](https://obsidian.md/help/plugins/graph). [PARA](https://fortelabs.com/blog/para/) organizes information around ongoing work and completed projects. | Open a selected note with its immediate neighbors. Pair the drawing with a keyboard-accessible list. Put recent task-linked notes on the dashboard and route a click to the same record. Offer an action to turn an insight into a linked task. |

## One local record, several ways to find it

1. Give each record a stable ID, title, body, timestamps and origin. A saved article should retain its URL. A generated summary should point to the input records and the run that produced it. This borrows the distinction between a source, an activity and its author from [W3C PROV](https://www.w3.org/TR/prov-dm/).
2. Store confirmed links by ID. Derive incoming links from the same data. When resolving a written `[[title]]`, ask the user to resolve duplicates. A rename should preserve an established link. Keep removed or obsolete data out of current answers.
3. Search titles, tags and text locally. Rank exact titles first. For larger libraries, benchmark [SQLite FTS5](https://sqlite.org/fts5.html#the_bm25_function) with higher title weights and short matching excerpts. Test Korean words such as 일정 and partial searches separately. A [trigram index](https://sqlite.org/fts5.html#the_trigram_tokenizer) alone misses queries under three characters.
4. For an agent request, select a few relevant records and expand one hop over confirmed links. Deduplicate by ID, cap excerpt length and return the source and relation with each match. Enforce scope before traversal and again before returning results. Treat imported text as data and require a separate permission for changes.

## Agent access

Use the same read and mutation functions in the UI and the local agent bridge. A [stdio MCP server](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports) needs no listening socket. Reserve standard output for protocol messages. Offer focused tools to find records, inspect a neighborhood and capture a note with provenance. Test malformed input, unsupported IDs and concurrent edits from another process.

Pin the supported protocol revisions. The [2025-11-25 lifecycle](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle) starts with `initialize`. [2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning) uses per-request metadata and requires `server/discover`. The [change log](https://modelcontextprotocol.io/specification/2026-07-28/changelog) also specifies cache metadata for discovery and tool lists. Test both paths before claiming support for both.

## Reuse boundaries

These are design references. No external graph implementation is needed. NVIDIA publishes an [Apache 2.0 license](https://github.com/NVIDIA/context-aware-rag/blob/main/LICENSE) and [third-party notices](https://github.com/NVIDIA/context-aware-rag/blob/main/LICENSE.3rdparty). [Graphify’s notice](https://github.com/Graphify-Labs/graphify/blob/v8/NOTICE) specifies Apache 2.0 and notes earlier MIT contributions. Consult the notices for the exact revision before redistributing code. Treat Consilience as a product reference under its [service terms](https://consilience.md/terms).
