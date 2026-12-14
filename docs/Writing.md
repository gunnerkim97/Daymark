# Writing room

Open **Writing room → New manuscript**. Name your first section and set an optional word target. Use the manuscript title menu to switch projects, rename one or adjust its target.

## From outline to finished text

1. Draft one section at a time. The arrow buttons beside the section number jump between sections. The up and down buttons move the current section in the outline. Its links and history move with it.
2. Use **Mark ready** when you finish a section. Typing in it again returns it to draft. The dashboard opens the first unfinished section of the most recently saved manuscript. Click its totals to read the whole piece.
3. Open **Sources → Pin** to select text from a saved Library note. Drag over the passage or select it with Shift and the arrow keys. **Highlights** also accepts a matching selection from Research. A pinned passage may contain up to 1,200 characters and 4,800 UTF-16 units.
4. **Cite** inserts a reference after the selection. **Quote** inserts an exact linked quotation and a reference. You can also drag a passage into the active draft to quote it. A compact window remembers your insertion point while the shelf covers the editor.
5. **Read** combines the current sections. **Compile** checks each linked passage and shows the exact Markdown for review. Choose **Save as…** to write the file. No external service is involved.

The outline counts your own words using the system word boundaries. Headings, linked quotations and references are excluded. Manuscripts can contain 300 sections, 500 pins and 2 MB of section text. Each section is limited to 120,000 UTF-16 units. Compiling supports up to 1,200 marker occurrences.

| Keyboard action | Shortcut |
| --- | --- |
| Add section in the editor | ⌥⌘N |
| Previous or next section | ⌥⌘[ or ⌥⌘] |
| Move section earlier or later | ⌥⌘↑ or ⌥⌘↓ |
| Inspect a marker at the cursor | ⌥⌘G |
| Name a version | ⌥⌘S |
| Preview Markdown | ⌥⌘E |
| Previous or next change in a comparison | ⌥⌘← or ⌥⌘→ |
| Return from a preview | Escape |

## Citations and disclosure

Each pin keeps the source identity, fingerprint, exact text and UTF-16 range, plus a line or page when available. The passage key in `⟦C:36A6FC8B⟧` identifies the pin. A `Q` instead of `C` includes the quotation. Keep both brackets intact. Command-click a marker to inspect its source. Use **Go to first use** in the passage menu to find its first citation. Repeated uses share one entry. The bibliography follows the first appearance of each pin, even after reordering. Unused pins contribute nothing to Markdown.

A changed or missing note, invalid marker or disabled Library blocks compilation of affected citations. **Edit marker** selects the problem text. **Inspect source → Repair** lets you select a replacement, including in another saved note. Check the previous passage with **Original**. When the original text occurs exactly once in the edited note, the picker preselects it. **Replace all uses** changes the pin for every occurrence after saving a version. Unpin an unused source in the passage menu.

The editor accepts plain text. Generated headings and linked prose escape Markdown formatting characters. The preview lists exactly which quotations travel under **Sources**. Enabling **Include source URLs** adds saved HTTP or HTTPS addresses to the bibliography. Inspect any private query parameters. Text and addresses you type directly travel as part of your own prose. Saving rechecks the manuscript and source versions against the preview.

## Save, compare and recover

Daymark saves the active section after a short typing pause and when you leave the editor. If another editor changed the manuscript, your local text becomes a separate **Recovered** manuscript. The other copy remains intact. When a write fails, the app retains your buffer in memory, offers a retry and asks before quitting with unsaved changes.

**Versions → Save version** keeps an immutable copy with the current outline and pins. Compare a named version with the current draft or another saved version. Step between changed lines, section moves, heading changes and pins. Restoring first saves a separate checkpoint of your current work. Removing a section, replacing or unpinning a passage and applying a rewrite also save checkpoints. Deleting a version permanently removes that checkpoint. Deleting a manuscript also removes its versions and review invitation or proposal. Library notes stay intact.

**Settings → Data & tools → Export JSON** leaves Manuscripts unchecked by default. Choosing it includes every current draft, including all pinned text, even for unused passages. Include Notes to preserve live references. JSON import and selective recovery add missing manuscripts and preserve conflicting local copies. Saving a SQLite backup also includes versions, review invitations and submitted proposals. Those private records stay out of selective recovery and portable archives. Keep backup and export files private.

## Optional review by a local client

Open **Review** on the section you want to share. Review the exact section title and body. **Share for 30 minutes** allows any CLI or MCP client with the necessary tools and access to this workspace to read that text. Markers remain literal. No other sections or passage text are added to that response. Check other permissions separately, including access to Library notes. A client may send text to a model or retain a copy. Daymark itself makes no model request in this flow.

```sh
daymarkctl writing invitations
daymarkctl writing read --token "$TOKEN"
daymarkctl writing suggest --json - < proposal.json
```

The proposal file contains `{"token":"INVITATION-UUID","body":"Revised text with all original markers in order."}`. The read tools are `daymark_writing_invitations` and `daymark_writing_read`. `daymark_writing_suggest` requires an MCP server started with `--write`. Desktop controls create invitations, close them and approve proposals.

Editing the manuscript, stopping sharing, receiving a proposal or reaching the time limit closes access. Turning off Writing room or Agents blocks these tools. A proposal stays separate until you review the changes and choose **Apply rewrite**. Any intervening manuscript change prevents application. You can inspect a stale proposal and discard it.

## Design references

[Scrivener’s overview](https://www.literatureandlatte.com/scrivener/overview) describes composing short sections alongside research and compiling longer work. [Zotero’s word processor guide](https://www.zotero.org/support/word_processor_plugin_usage) explains how citations and their bibliographies stay connected. Writing room uses local, versioned passages and a numbered reference list. The generated file uses [CommonMark headings and escapes](https://spec.commonmark.org/0.31.2/).
