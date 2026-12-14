# Watchlist

Keep a print brief, policy or field guide under review. Choose a version to save, compare a later version, and check the work that cites it. Watchlist starts empty. It has no timer, directory watcher, model request or network service.

## Review a change

1. Open **Watchlist → Add source**. Choose a local UTF-8 text or Markdown file, or select an available Library note. Inspect the proposed copy and choose **Save baseline**.
2. Use **Link a task** to connect existing work to the whole source. Choose **Choose a line** first to pin one precise requirement. Pick a line in the latest saved copy, then select **Link** next to a task. Only IDs and the line number are stored. The task stays unchanged.
3. After receiving a revision, open the source and choose **Compare**. A file must be selected again. A note is read by its original ID. Switch between **Changes** and **Full text**, then choose **Save version**. A warning appears if two files of three or more lines have no nonblank line in common. Canceling or choosing identical content leaves the history untouched.
4. Read the two copies side by side. On narrow windows they stack. Expand either version for its full text, capture time and SHA-256 digest. Use **Show context** for adjacent lines and the paragraph button for spaces, tabs and line endings.
5. Check quotes on the selected lines. Follow the source links to review a task, note, decision, Research question, manuscript or study card. Following a Research highlight scrolls to its saved quote. A changed quotation suggests a reason to check the work. The owner decides whether a revision is needed.
6. Use **Mark reviewed** or **Review and continue**. To assign work, choose **Create task**, write the title, optionally choose a project and day, then confirm. **Use as title** copies the displayed wording into the editable task draft. Only the confirmed title and task options go into Tasks. Work saved there follows the ordinary Tasks permissions and export rules.
7. **Reopen** reverses a review and keeps any created task. A new version gets its own review state even when it has the same text as a historical version.

Use **⌘⌥←** and **⌘⌥→** for adjacent changes. **⌘Return** reviews the current change or reopens a reviewed one. The numbered change button opens a searchable list with a pending-only filter. The version menu includes earlier comparisons and the first baseline.

The dashboard opens sources in order of their earliest pending comparison. **Follow-up tasks** opens the task itself or its exact originating change. Both cards support Glance, Standard and Wide. Tall and Large combine the cards. Disabling Tasks hides the companion and task commands. Hiding a card keeps its module available.

## How a comparison works

- Watchlist accepts one local `.txt`, `.md` or `.markdown` file at a time. Each copy can have up to 256 KiB of UTF-8 text, 2,000 lines and 12 KiB per line. Select ordinary local files without symbolic links, aliases or iCloud management. Choose a smaller or local copy if needed.
- The copy retains the exact text, including line endings and Unicode representation. A Library copy includes its title and hashes identifying its saved revision and source address. A changed address is reported separately. The raw source URL stays in Library. The file label uses the initial basename. Renaming a file without editing its text creates no change.
- The comparison interns exact line bytes and uses a bounded longest common subsequence. It pairs globally unique reordered lines, marks repeated lines as uncertain, and compares replacements positionally only in equal-sized gaps. Unequal gaps become separate additions and removals. A single review covers all ending-only changes and lists each affected line. Highlighting keeps composed letters and emoji together.
- Each saved version has an immutable UUID, a previous-version pointer, a checksum and a fixed line map. A short transaction checks the expected review generation, live note revision and stored copies before recording a review and any task together. Planned task days are local calendar dates. Capture times are absolute instants.
- Other clients can update a note or change a permission. Reopen the comparison after an external edit. If the text changed, compare the current note before continuing. Earlier unreviewed changes remain available through the version menu.

## Reading evidence

Whole-source links use explicit record IDs, including pinned tasks, note links, decisions, Research sources and saved bibliographies. An earlier-version label means the record’s fingerprint matched that copy. A different fingerprint can refer to a version outside the selected pair. Similar text, a shared tag or an ambiguous title never creates a link.

A Research highlight must match its saved position, source title, address and exact quote. A Writing or Rehearsal passage must match its saved note revision and range. The comparison checks both ends of the document for repeated quotes. A changed position alone can result from editing an earlier line.

| Label | What to check |
| --- | --- |
| Quote no longer found | The earlier quote is absent from the selected revision. Review the original reference. |
| All copies removed | The wording occurred more than once in the earlier text. No exact occurrence remains. |
| Quote shifted | One exact occurrence remains at a different offset. Inspect its new context. |
| Repeated quote | The wording occurs more than once. The location is uncertain. |
| Quote still present | The exact wording remains at its earlier offset. Nearby text may have changed. |
| Check original quote | The saved position or revision cannot be verified against either copy. Open the owner to inspect it. |

File and Library watches can each hold 24 manual task links. A line link records the saved version and line number. Select a nonblank line up to 1,200 characters. Watchlist checks whole-line text byte for byte and ignores its terminator. When the same text appears multiple times, check the original before assigning work. A follow-up created on an added, edited or reordered line can also appear in the next comparison. **Manage task links** lets you remove a manual link without editing the task.

Links are calculated on demand from current records. They are never rewritten automatically. The view displays up to 200 references and flags a limited result. It uses no Memory claims, derived similarity, diary entries or agent runs. The distinction between text and position follows the [W3C Web Annotation selectors](https://www.w3.org/TR/annotation-model/#text-quote-selector). The snapshot design draws on [Obsidian’s file recovery workflow](https://obsidian.md/help/plugins/file-recovery), with explicit selection and a fixed version count here.

## Privacy, backup and removal

Watchlist allows ordinary notes and text sources. Generated summaries and notes from agent runs are excluded. Library visibility, linked task visibility, private tags, explicit Memory exclusions and a conservative credential screen also apply. The screen cannot recognize every secret. Review text before saving. If a source is deleted or becomes private, its Watchlist copies are hidden. Restore access to view them again or use **Hidden sources → Remove copies**.

Each watch retains up to 24 versions until removed. Start a new watch at the limit to keep the old history. A full watch still allows review of saved copies and warns when the live note has changed. Every action rechecks the live revision observed when you opened it. Turning Watchlist off in Settings preserves records and removes its active entry points. A full SQLite backup includes the watches and their copies. Portable workspace JSON and CSV exclude Watchlist copies. Protect backups as carefully as the original workspace. A previous full backup is the recovery path after removal.

**Remove saved copies** deletes the selected watch, version history, links and reviews in a single transaction. It leaves the original file or Library note, independently created tasks and existing backups intact. No file path, permission bookmark, answer text, linked record title or owner comment is persisted with a link. The watch retains the originally selected file basename.

## Tool access

`daymarkctl watchlist status` and the read-only MCP tool `daymark_watchlist_status` take no arguments. Both return only `sources`, `savedVersions` and `pendingChanges` for accessible sources. They omit per-source counts, names, IDs, hashes, quotes, text, links and timestamps. Turning off Watchlist blocks calls on existing connections too.

## Reproduce a review in the isolated renderer

```sh
swift build -j 2
scripts/memory-library.sh
SKIP_BUILD=1 DAYMARK_PAGES=watchlist,watchReview,watchTasks,watchCards,watchFile,watchProposal scripts/preview.sh watch 1220 832
SKIP_BUILD=1 DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=watchlist,watchReview,watchCitation scripts/preview.sh watch-dark 1110 770
SKIP_BUILD=1 DAYMARK_EMPTY=1 DAYMARK_PAGES=watchlist,watchCards scripts/preview.sh watch-empty 620 620
SKIP_BUILD=1 DAYMARK_WATCH_CHECKS=1 DAYMARK_PAGES=watchReview scripts/preview.sh watch-checks 1220 832
```
