# Check the references in an answer

Open a question in **Research** and choose **Write answer**, **New revision** or **Use draft**. The **Draft** tab includes the text, numbered sources and an option to include highlights. **Cite** appends a marker such as `[2]`. Use `[2, p. 4]` to indicate a page.

![A citation review separates renumbered and unresolved references, and highlights each number inside its paragraph](images/citations.png)

1. Open **Citations**. Each card shows one marker, the line in the draft and a short excerpt. A repeated number has its own card at each occurrence.
2. **Read source** opens the local copy. Search the text or check saved highlights. The review checks which note is linked. You decide whether it supports the statement.
3. Use **Unresolved** to focus on missing numbers. **Assign source** and **Change source** affect just one marker and drop its old page number. **Remove** keeps the surrounding sentence.
4. Press **⌘S** or choose **Save answer**. If a source changed while you were writing, refresh the source list. Review the updated draft before saving again. Each answer is a new Library note linking to the earlier answer.

## When a number changes

The question keeps an index for the latest answer, containing source identifiers in citation order, fingerprints of their titles, addresses and text, and the answer’s identifier, response length and body fingerprint. This metadata accompanies the question in an archive. The source bodies stay in their own notes.

When you revise a recognized answer, the current source order determines the new numbers. A source retained under another number keeps its page reference. A changed title, address or body appears as **Source edited**. A detached or missing source leaves an unresolved marker such as `[?2]`. Another note with the same title cannot silently replace it.

An agent response, a legacy answer without an index or an answer manually edited in Library may use a different numbering scheme. Daymark marks its numbered references for manual review. A saved answer can still include bibliographic entries for removed sources that were never cited. A missing source cannot support a new citation.

The checker covers single numeric markers and numeric page locators. It skips common code examples, escaped markers, Markdown links and double-bracket note links. Write grouped references separately as `[1] [2]`. Other conventions, prose and page accuracy need human review. The maximum is 2,000 markers per answer.

## Inspect from an agent

```sh
daymarkctl research citations --id "$QUESTION"
daymarkctl research citations --id "$QUESTION" --answer "$DRAFT" --limit 20
daymarkctl research answer --id "$QUESTION" --answer "$DRAFT" --digest "$DIGEST"
```

The first command inspects a prospective revision of the latest answer, including any renumbering. The second checks your own text against the question’s current source order. A draft with no unresolved citations returns a digest of that draft, question version and source fingerprints. Pass it to the write to prevent an earlier review from authorizing a changed answer. An agent must establish the intended source of every numbered reference before supplying a draft.

The MCP read tool is `daymark_research_citations`. The response omits passages unless you request `--excerpts true`. The stored source titles are visible. Source bodies and comments are excluded from this report. The write needs write access.
