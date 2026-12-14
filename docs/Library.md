# Library

Capture a note, follow an idea to its source and turn the result into a task. Notes and relationships work without an agent connection. [Design research](research/memory.md) explains the choices.

## A first session

1. Choose **New note** in Library or on its dashboard widget. Give the note a title. Add text, an optional HTTP or HTTPS source and comma-separated tags. Save with ⌘S.
2. Choose **New linked note** to make a follow-up. Alternatively, open the editor and choose **Link notes** to attach an existing record. These links follow an ID through a rename. A written `[[title]]` resolves dynamically when the title matches exactly one other note, ignoring case. A rename, ambiguous name or missing record leaves a written reference unresolved.
3. Choose **Map** to explore the selected note. Solid lines mean saved links, references or backlinks. Dashed lines indicate a shared tag or task. Select another node to explore it or select the center to read it. Larger neighborhoods show six nodes at a time. The list beneath the map offers the same navigation and lets you save a suggested link.
4. **Make a task** creates an inbox item, copies the tags and optional website, and attaches it to the note. To attach an existing task use the editor. **Ask an agent** opens a run with the note selected. These actions appear when their modules are enabled.
5. Search by title, text, tag, origin or source address. Space-separated terms must all match. Use `#plan` for tag prefixes. Filter to sources, notes with tasks or notes without links. A narrow window shows the list and the reader one at a time.

## Portability

Use the toolbar menu to import one or more UTF-8 Markdown or text files (4 MB each, 32 MB per batch). A leading level-one heading supplies the title, with a filename fallback. Files from other editors retain the full text. Use the reader menu to export a note or the toolbar menu to export the library to a new folder. Exports contain a flat YAML header with JSON values and the original body. Importing a Daymark export preserves IDs, timestamps, origin, tags and link targets. Existing IDs are skipped, and task references require a matching local task. Importing ordinary Markdown twice makes two independent notes. Exported files contain readable content and source metadata, so choose an appropriate destination.

The reader renders inline Markdown and literal line breaks. Long documents of 64,000 UTF-8 bytes or more display as plain text. Written links still appear under Connections. External websites open only on user action. Imported origin labels reflect file metadata and do not authenticate the author.

## Adding an integration

Construct `LibraryIndex(notes: try db.all(Note.self))` from the current database snapshot. `search` returns ordered records. `related(to:includeSuggestions:)` explains the relationship to each neighbor. `context(query:taskID:noteID:limit:characterLimit:)` produces excerpts suitable for agent tools. Default limits are 6 records and 4,000 text characters. The hard limits are 16 and 32,000. A supplied ID scopes roots, then context can include their direct links, written references and backlinks. Shared tags and task suggestions never cause further traversal. Without IDs, a nonempty query is required. For stricter permissions pass only the allowed records into the index. The character limit excludes JSON structure, IDs and dates.

Use `LibraryDocuments.save` with the original snapshot to detect conflicting edits. A human editor can save a copy when another writer updated the note. The dashboard uses the latest note and draws at most two actual connections, falling back to other recent notes when the latest is isolated. Test both paths, dark mode and the compact reader whenever changing the graph.
