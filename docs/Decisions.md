# Keep a decision log

Open **Library → Decisions** or search **Decision log** with ⌘K. In a narrow window, use the Library actions menu. A decision is a Library note with a stable topic and a version number. Each revision has its own title, reasoning and links. You can read the history offline.

## Record a choice

1. Choose **New decision**. Name the topic, such as “Paper for the first edition”. Write the choice in one sentence and explain what made you choose it.
2. Use **Cite notes** for up to 12 supporting notes, **Link task** for the work involved and **Review on** for a follow-up date. You can also start from a note’s **Use as decision evidence** menu.
3. Choose **Review** or press ⌘Return. Check the decision, sources and task. Choose **Record decision** or press ⌘S. A changed source or previous version requires a fresh preview. Undo is available until the notice disappears and checks for newer edits and links.

The log shows the latest entry per topic. Choose **Review due** for current decisions due today or earlier. Due reviews also appear in [Briefing](Briefing.md). Checking one off there dismisses it for the selected day. **Revise** can reaffirm the wording with a new reason and next review date, or record a change. If a choice no longer applies, use the menu next to **Revise** to retire it with a reason. **Reopen** starts another version. Old sources stay with their version. Choose the evidence relevant to the new one.

## What a source label means

| Label | Meaning |
| --- | --- |
| As cited | Title, body and source URL match the values at save time. |
| Changed | At least one of those values changed. Open the note to read its current text. |
| Cited note unavailable | The note was removed or omitted during transfer. |

Daymark saves a fingerprint of the note, so a citation does not preserve a private copy of a deleted document. It does not fetch or verify the website. Keep a separate excerpt in your reasoning if the exact wording matters.

**History** opens each version. The graph distinguishes earlier versions from supporting notes. Two equally recent revisions of the same version number imported from different copies remain unresolved. Missing replacements also show a warning. Review the imported material and record a new topic when you need to reconcile incompatible branches.

A decision pinned from its Library note keeps that version on Dashboard. The status and **History** button help you see when it has been superseded. Agent request previews label a selected decision with its version and state. Selecting a decision does not automatically attach the source notes.

## CLI and MCP

Run [daymarkctl](CLI.md) with the same workspace as the app.

~~~sh
"$DM" decision list --view due
"$DM" decision preview --topic Paper --title "Use uncoated stock" --rationale "Less glare" --review tomorrow
~~~

Inspect the result. Repeat the preview inputs with the returned ID and digest to save.

~~~sh
"$DM" decision record --topic Paper --title "Use uncoated stock" --rationale "Less glare" --review tomorrow --id "$ID" --digest "$DIGEST"
"$DM" decision show --id "$ID"
~~~

For a revision, supply the previous version’s ID with --previous and the same topic. Include --retire for a retirement. The preview checks the source UUIDs given in --sources. The reviewed ID prevents duplicate submission, and a changed input or source invalidates the digest. Use decision list --view all for the complete history. By default only current decisions appear in the CLI list. The MCP server exposes list, show and preview in read-only mode. Recording a choice requires write permission.
