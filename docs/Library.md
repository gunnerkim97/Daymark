# Library

Use **Make study card** in a note’s actions menu to [practice a passage](Rehearsal.md) or hide a phrase.

Press **⇧⌘R** for [Recall](Recall.md). Review matching passages before copying quotations or preparing an agent request.

Press **⇧⌘M** to [take meeting notes](Meetings.md). Keep decisions with the notes, then review which follow-ups should appear in Tasks.

Capture a note, follow an idea to its source and turn the result into a task. Notes and relationships work without an agent connection. [Design research](research/memory.md) explains the choices.

Use the [decision log](Decisions.md) to keep a choice, its evidence, and later revisions together. Open a note’s actions menu to cite it.

## A first session

1. Choose **New note** in Library or on its dashboard widget. Give the note a title. Add text, an optional HTTP or HTTPS source and comma-separated tags. Save with ⌘S.
2. Choose **New linked note** to make a follow-up. Alternatively, open the editor and choose **Link notes** to attach an existing record. These links follow an ID through a rename. A written `[[title]]` resolves dynamically when the title matches exactly one other note, ignoring case. Use [Link review](LinkReview.md) to resolve ambiguous or missing titles and choose a destination that stays linked through renames.
3. Choose **Map** to explore the selected note. Solid lines mean saved links, references or backlinks. Dashed lines indicate a shared tag or task. Select another node to explore it or select the center to read it. Larger neighborhoods show six nodes at a time. The list beneath the map offers the same navigation and lets you save a suggested link.
4. **Make a task** creates an inbox item, copies the tags and optional website, and attaches it to the note. To attach an existing task use the editor. **Ask an agent** opens a run with the note selected. These actions appear when their modules are enabled.
5. Search by title, text, tag, origin or source address. Space-separated terms must all match. Use `#plan` for tag prefixes. Filter to sources, notes with tasks or notes without links. A narrow window shows the list and the reader one at a time.

## Portability

Use the toolbar menu to import one or more UTF-8 Markdown or text files (4 MB each, 32 MB per batch). A leading level-one heading supplies the title, with a filename fallback. Files from other editors retain the full text. Use the reader menu to export a note or the toolbar menu to export the library to a new folder. Exports contain a flat YAML header with JSON values and the original body. Importing a Daymark export preserves IDs, timestamps, origin, tags and link targets. Existing IDs are skipped, and task references require a matching local task. Importing ordinary Markdown twice makes two independent notes. Exported files contain readable content and source metadata, so choose an appropriate destination.

The [reader](Reading.md) formats headings, steps, code, quotations and tables. Select **Show source** to see the original Markdown. Written links also appear under Connections. Imported origin labels reflect file metadata and do not authenticate the author.

New routine notes have a structured view. A morning plan separates scheduled work from the inbox. A wrap-up shows what you finished and what is still open. Feed and starred-repository digests use one card per source. Task rows open the linked task if it still exists. Editing the body of a digest switches to the standard Markdown reader. The Daymark archive keeps unedited snapshots. Markdown exports and imported notes use the portable text. Existing notes stay unchanged.
