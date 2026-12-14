# Reading packs

Choose what an assistant can read through a dedicated MCP server. Give the reader exact passages from one job, then follow the citations in the reply on your Mac.

## Choose excerpts

1. Open **Reading packs → New pack**. Give it a private name. Choose a note, a task title, an agent answer or a saved Table Lab finding. A finding offers only its name and result. Select a few lines and press **⌘Return**. You can also start from **Library → Recall → Review selection → Pack**.
2. Move and remove excerpts. Save with **⌘S**. A saved edition keeps fixed labels. Use **Duplicate as new edition** to make a revised selection. Remove an outdated excerpt and add the current one when needed.
3. Open **Preview reader** and review **Exact JSON** before saving a plain file. Every entry contains only its evidence label and text. The file also identifies its format. Any identifying words, links or IDs in your selection remain visible. Clear a search to save the entire file.

![Only approved text is in the reader](images/pack-preview.png)

Each pack holds up to 48 passages, with 12,000 UTF-8 bytes per passage and 120,000 bytes total. The label order determines which excerpt becomes E1.

## Connect one client

Use **Save JSON**. The next screen offers the MCP configuration for this file and app location. Merge the entry into your trusted client's MCP settings and restart the client. Daymark never edits those settings. Check other configured servers, filesystem access, tools and provider retention before starting. A client may send excerpts to an external model.

The bundled `daymarkctl pack-mcp --file /absolute/path/Reading.json --sha256 DIGEST` reads the selected file once and checks the expected SHA-256 value at launch. It exposes `daymark_pack_list`, `daymark_pack_search` and `daymark_pack_read`. List and search give evidence IDs and character counts. Read takes one label, such as E1. This process opens no workspace, accepts no per-request paths and has no model or editing tools. An already running reader keeps the original selection in memory even if you replace the file.

## Check the answer

Ask for citations like `[E1]`. Open the exact saved edition and choose **Reply → Add reply**. Paste the response, then save. Click any matched reference to compare the original passage with its current source. An unknown label is flagged. Matching an ID identifies a passage. Read it to judge the claim. A later edit elsewhere in a note can leave your exact passage intact.

![Following a returned answer with known and unknown references](images/pack-answer.png)

The widget’s **To check** count covers packs with missing sources, passages no longer present or findings from earlier tables. A disabled source module stops live comparisons while the saved excerpt remains available. Turning off Reading packs hides its app controls. It cannot revoke a file already distributed.

A full SQLite backup keeps local editions, source links and answers. The general workspace JSON and ordinary agent commands omit these receipts. To remove a pack, delete its local copy, remove the separate exported file and client configuration, and stop any running reader. Other copies and external history remain outside Daymark’s control.

## Design rationale

An [Obsidian user raised a concrete concern about searches across private folders](https://github.com/coddingtonbear/obsidian-local-rest-api/discussions/234). A separate fixed file gives the reader one inspectable source for listing, search and lookup. The dedicated reader shares the JSON-RPC handler and schema validation used by [Daymark MCP](MCP.md), with independent tool declarations. The [current MCP tools specification](https://modelcontextprotocol.io/specification/2026-07-28/server/tools) and the [earlier tools specification](https://modelcontextprotocol.io/specification/2025-11-25/server/tools) guide discovery and calls. Both are tested against a temporary uncreated workspace path in `Tests/CLI/reading_packs.py`.
