# Research

Start with a question you need to answer. In **Research**, type the question or choose a task. Use **Add source** to gather evidence. Each source is a Library note, so it can participate in the same graph as your other notes.

## Collect evidence

| Source | What happens |
| --- | --- |
| Library | Select one or more existing notes by title or tag. Linking keeps the original note and its task unchanged. |
| Text | Paste an excerpt, give it a title and optionally add a public HTTPS address. |
| Web | Choose **Load preview** to request a public HTTPS article. Inspect the extracted text before saving. The reader accepts static UTF-8 HTML or plain text, up to 3 MB per response and 512 KB of extracted text. It runs no page scripts and sends no stored cookies. For sign-in pages, cross-site redirects or incomplete text, paste a passage you can use. |
| PDF | Select a local, unlocked PDF that permits text copying. Choose up to 80 pages from a file up to 32 MB. [Apple PDFKit](https://developer.apple.com/documentation/pdfkit/pdfpage) reads selectable text. Page numbers count from the first physical page. The note stores text, page markers and the file name. The original file and folder path stay out of the database. Scans need text recognition before import. |
| Papers | Enter keywords and choose **Search Crossref**. The [Crossref public API](https://www.crossref.org/documentation/retrieve-metadata/rest-api) receives the search terms. Results include bibliographic metadata and a DOI link. Follow the DOI to read the paper and add passages separately. The client follows the [public query limits](https://www.crossref.org/documentation/retrieve-metadata/rest-api/access-and-authentication) and reuses recent results in memory for five minutes. |

Only **Load preview** and **Search Crossref** fetch remote content within this importer. Opening a source link launches the browser. No search or import invokes a model.

## Read, decide and revisit

- Click a source title and select a passage. Add a comment if useful, then press **Highlight**. Quotes come from the selected text, with a PDF page number when available. Each question can hold 100 sources and 300 highlights.
- Mark a source read with the circle beside its title or the reader’s **Mark read** control. The dashboard shows up to three recently changed questions. Each ring tracks sources you marked read. The checkmark means an answer is saved. Click a row to reopen that exact question.
- Choose **Write answer** and use **Cite** to append a numbered reference. Saving creates a Library note with a bibliography, source links and optional highlights. A new revision links to the earlier answer so edits remain available. Export the answer as Markdown from Library.
- With Library and Agents enabled, **Ask an agent** opens a draft. It suggests up to six sources, favoring those marked read. Remove anything unnecessary, check the destination and use **Preview request** before running. Review any proposed citations against the originals. **Use draft** copies a completed researcher response into an editable answer.
- For local tools, run `daymarkctl research list`, then `daymarkctl research show --id <uuid>`. See each command’s `--help` for adding a question, attaching notes, marking a source read, highlighting a passage or saving an answer. Attaching a note never fetches a URL.

Follow [Check the references in an answer](Citations.md) to revise citations, compare edited sources and review number changes before saving.

Choose **Study card** in a source, or the card button beside a highlight, to [practice from the original passage](Rehearsal.md).

## Retention

Detaching a source removes its highlights from that question. Deleting a question removes the question and its highlights while leaving all notes and tasks in place. A saved answer retains the passages included in it. Turning the module off hides its page and widget and preserves the records.

For transfer, include **Research**, **Notes** and associated **Tasks** in the portable archive. A full SQLite backup also contains the research records. Source text, comments, answers and source addresses can be private. Review their contents before sharing.
