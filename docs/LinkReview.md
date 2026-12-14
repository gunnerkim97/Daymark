# Review written links

Two notes can share a name. If you write `[[Proof notes]]` in a print checklist, Daymark needs to know whether you meant the paper sample or the copy edits. You can make that choice for this checklist and keep the original wording.

## Choose a destination

1. In [Library](Library.md), open the toolbar’s **Library actions** menu and choose **Link review**. For one note, open **Note actions** and choose **Review written links**. The **Review** button under Connections goes straight to that note’s unresolved titles.
2. In **Needs review**, choose a title. Each card shows the source note and first line number. The count combines repeated uses in the same note, ignoring case and spaces at the ends.
3. Read the highlighted sentence. Matching titles appear first. Compare the excerpt, origin, date and short ID. Search by title, tag or ID to find a renamed note. The arrow opens the candidate in Library and leaves the choice unsaved.
4. Choose **Review** and compare **Before** with **After**. **Save change** or **⌘S** applies the choice. Press Esc to step back. **Undo** reverses the most recent change while the sheet is open, provided the relevant records still match.

![A print checklist with two references to Proof notes. The review shows no previous destination and the proposed meeting note.](images/link-review.png)

| Section | What it means |
| --- | --- |
| Needs review | A title is missing or ambiguous, points to the source itself, or has lost its chosen destination. |
| Chosen | The link follows a specific note through renames. **Change** lets you select a new note or preview **Use title matching**. |
| By title | Exactly one Library note matches the written title and it is a different note. You can choose it explicitly before a rename. |

Title matching can change when a note is renamed, added or removed. A saved choice stays attached to its destination’s ID. If that destination disappears, the link returns to **Needs review** even if another note has its old name. Restoring title matching can leave a link unresolved. The preview shows that outcome before you save.

Other source notes keep their own choices. Editing away the last occurrence of a title and saving drops that choice. Escaped brackets, code samples and Markdown web link labels are excluded. The reader, backlinks, [Paths](MemoryPaths.md), workspace map and [Recall](Recall.md) use the same destinations.

## Storage and recovery

Review runs locally without a model or network request. Saving changes the source note’s choice metadata and modification time. Its text, attached tasks, manually added links and destination notes stay intact. A new choice applies to every use of that spelling in the source note. You can save up to 5,000 distinct choices per note.

SQLite backups, Daymark archives and Daymark Markdown exports retain choices. A Markdown header may contain written titles and destination IDs. If you import only the source, a missing chosen note stays unresolved until you import its original ID or select another destination. Use Library to edit exported titles with saved choices. Daymark rejects inconsistent choice metadata on import.

## CLI and MCP

The following commands assume `DM` points to the bundled `daymarkctl`. Substitute the source and target IDs from the audit. Review the returned proposal before running the write command.

```sh
"$DM" graph audit
"$DM" graph audit --state ambiguous --query "Proof" --limit 10
"$DM" graph review --note "$SOURCE" --title "Proof notes" --target "$TARGET"
```

`graph audit` lists unresolved titles by default. The `state` filter accepts `unresolved`, `missing`, `ambiguous`, `chosen`, `automatic` or `all`. Filter by `note` ID, search the source or written title with `query`, and pass `nextOffset` back as `offset` for another page. The page size defaults to 20 and tops out at 40. Each result includes its first line, a zero-based UTF-16 range including brackets, the number of uses and up to six matching notes. Audit and review return titles and origin metadata without surrounding note text.

```sh
"$DM" graph resolve --note "$SOURCE" --title "Proof notes" --target "$TARGET" --digest "$DIGEST"
```

Use the exact `digest` from `graph review`. To clear a choice, set `--target auto` for both steps. A changed source, relevant destination or set of matching IDs requires a fresh review. A review digest checks for changes and grants no permission on its own.

MCP exposes `daymark_graph_audit` and `daymark_graph_review` in read-only mode. `daymark_graph_resolve` requires [write access](CLI.md). Review one source and title at a time.

## Design notes

[Obsidian’s internal links](https://obsidian.md/help/links) can update after a rename, and its [backlinks view](https://obsidian.md/help/plugins/backlinks) shows incoming references. Both informed the decision to show the original sentence and its source before choosing a destination.

[DEVONthink’s WikiLinks](https://www.devontechnologies.com/blog/20230613-wikilinks) rely on names, while [item links](https://shop.devontechnologies.com/apps/devonthink/linking) identify individual records. Daymark uses the typed name as the starting point. An explicit choice records the target ID separately so the sentence survives a rename unchanged.
