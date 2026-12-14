# Recall a passage

Press **⇧⌘R** or choose **Recall** in [Library](Library.md). In a narrow window, use the Library actions menu. To limit the search to the note you are reading, open its menu and choose **Find passages in this note**.

## Try it with the photo essay

1. Search for `"ferry crossing"`. The highlighted words in **Interview highlights** come from the saved text.
2. Turn on **Linked context**. A separate card explains how **Field journal outline** connects to the note. This extra passage may contain none of the search words.
3. Open a card or press Return. Read the surrounding lines. The bar marks the exact passage. **Matches saved note** means the excerpt still matches the local record. The author’s claims and any outside website remain unchecked.
4. Choose **Copy citation** to copy the excerpt, title, location and source links. Choose **Open note** to read the full note. **⌘[** returns to the previous view. **⌘F** focuses the search field and ↑ and ↓ move between results.
5. Check up to six cards, including cards from different searches. Open **Review selection** to remove an excerpt, copy all citations or choose **Ask an agent**. The draft uses only the chosen quotations, titles and available page and line numbers. It contains no attached notes, tasks, source URLs or Daymark IDs. Review the draft and provider before sending. Closing Recall discards the selection.

Use **More citation actions → Make study card** to [practice a verified passage](Rehearsal.md).

## Choose the evidence

| Search | What qualifies |
| --- | --- |
| `ferry departure` | Both words close together on a source line. The title can supply a missing word. |
| `"first departure"` | One continuous phrase. Straight and curly double quotes work. |
| `일정 #원고` | A two-syllable Korean match and a note tag beginning with 원고. |
| `#jour` | The opening line of each note with a matching tag prefix. |
| **All notes** menu | A single note, or notes attached to a specific task or to tasks in a project. The short IDs distinguish repeated names. |

Words match inside longer words. Search ignores case, diacritics and width differences. The quote preserves the source’s original characters. A query can have up to 12 words, quoted phrases or tag filters within 240 UTF-16 units. Keep a phrase on one line.

A direct phrase match ranks ahead of a looser group of words. Compact matches, title agreement and recently edited notes help order similar results. A card marked **Title** cites the title itself. Up to three passages per note keep a long document from filling the whole list. Narrow the search to one note for up to 256 passages. The count reflects these limits. The reader can show a longer excerpt than the card.

**Linked context** starts off. It adds up to six opening passages from direct links, backlinks and written references resolved by title or [explicit choice](LinkReview.md) around the current page of matches. The direction label names the matched note. With a single note selected, linked context can reach a neighboring note. Task, project and tag restrictions continue to apply to every added passage. Neither shared tags nor a common task create a citation. [Note paths](MemoryPaths.md) can explain longer connections.

## Read from the CLI or MCP

Both tools are read-only. Set `DM` to the bundled command-line tool and substitute a real note, task or project ID as needed.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
"$DM" graph recall --query '"ferry crossing"' --linked true
"$DM" graph recall --query '일정 #원고' --task "$TASK_ID"
"$DM" graph recall --query 'print' --project "$PROJECT_ID" --limit 8 --offset 0
"$DM" graph recall --query 'departure' --note "$NOTE_ID"
"$DM" graph passage --anchor "$ANCHOR" --context 180
```

| Tool | Result |
| --- | --- |
| `daymark_graph_recall` | Ranked `items`, a separate `linked` list with direction and source ID, `total`, `matchingNotes`, `clippedNotes` and optional `nextOffset`. Pages default to eight direct matches and permit 1–24. Supply at most one of `note`, `task` or `project`. |
| `daymark_graph_passage` | A verified `citation` with optional `before` and `after` text. Supply `citation.anchor` from a result or use **Copy verification anchor** in the reader menu. Context defaults to zero, up to 800 characters on each side. |

Each **citation** has a note UUID, `daymark://` link, field, quote, origin, timestamp, optional source URL, location and anchor. Line numbers start at 1. PDF excerpts can also carry a page number from the import markers. `citation.range` uses zero-based UTF-16 location and length in the original field, matching [Research](Research.md) selections. `highlights` use the same units within the quote. `titleHighlights` apply to the displayed title. A passage spans at most 440 UTF-16 units.

The anchor binds the note ID, field, coordinates and a SHA-256 fingerprint of the saved record. An edit, deletion or mismatched anchor requires a fresh search. A changed title can invalidate an old anchor even when the quoted words remain unchanged. Treat the anchor as opaque. The regular note link opens the current note. The anchor checks the original version.

Search uses the current records on this Mac. It creates no persistent index, fetches no websites and calls no model. Clipboard text may contain private excerpts and local links. A connected [MCP client](CLI.md) with read access can see saved content.

## Design references

[W3C text selectors](https://www.w3.org/TR/annotation-model/#text-position-selector) informed the combination of exact words, coordinates and a version check. Daymark uses native UTF-16 ranges and its own anchor format. [Contextual Retrieval](https://www.anthropic.com/research/contextual-retrieval) explains the ambiguity of detached excerpts. Here, the saved title and adjacent lines provide context without generating new text. [GraphRAG Local Search](https://microsoft.github.io/graphrag/query/local_search/) informed the separation between source text and nearby graph records. [SQLite’s trigram tokenizer](https://sqlite.org/fts5.html#the_trigram_tokenizer) has a three-character threshold for full-text queries. Daymark’s literal matcher supports shorter strings such as 일정.
