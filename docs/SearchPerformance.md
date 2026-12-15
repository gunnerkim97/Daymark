# Search and jump

Press **⌘K**. Type part of a title, a step or a note. Try **#photo** to match a tag prefix or **검토 #사진** to require both a phrase and a tag. Use the menu next to the search field to narrow the results to one kind of record. **↑** and **↓** move between matches, **Return** opens the highlighted row and **Esc** closes search. The task creation row opens a draft.

Search covers visible tasks, projects, milestones, notes, research questions, run titles and summaries, routines and task views. Task matches can include a project name or a checklist step. With Projects disabled, the palette still finds tasks by their project name. Project and milestone destinations disappear. A filter never adds results from a hidden module.

## Find a link or a similar passage

The default results include a few connections from the current local Memory index. **⌘G** isolates those links. **⌘Y** switches to [Meaning](Mac.md#search-by-meaning). Press the same shortcut again to return to ordinary search.

After 330 ms without another edit, Meaning encodes the current phrase with the selected on-device model. The Rust index ranks vector matches without adding keyword scores. Daymark checks the source permissions and index version again before displaying up to 12 distinct tasks, projects, notes, research questions or routines. The type filter applies within a limited candidate list. A busy index or a filter with very few matching passages can leave the desired item out. Try a more specific description or use literal search.

## What affects the order of text matches

All search terms need to match. A complete title ranks highest. The beginning of a title gets more weight than a match within it. Tags rank above a match in the body. An open task has a small advantage over a completed one when their text scores are equal. A matching tag or date has its own label. Search shows up to 35 matching records in addition to available commands.

A quick Return can arrive before the records finish loading. The palette remembers the selection for that input. Further typing, changing the scope or changing module availability cancels the pending action. The palette checks for edits made by another app or the CLI before opening a result. If the selected record was renamed out of the results, the new occupant of that row stays closed.

The [CLI and MCP](CLI.md) use the same scoring and excerpt rules. Access to records through authorized tools is independent of desktop module preferences.

## How the search works

The palette reuses the current immutable record snapshots across keystrokes. It fills missing snapshots on a background worker and validates the workspace revision before installing them. A changing query cancels obsolete matching work. Scope and module availability are part of the identity of each request, and filtering happens before the result limit.

The matcher scans up to four contiguous partitions. Each keeps its own best matches. A stable merge in source order preserves ties across the partitions. A direct UTF-8 comparison covers bounded search terms in ASCII, common punctuation, precomposed Hangul syllables and CJK Unified Ideographs. Other text uses Foundation’s case, diacritic and width insensitive comparison. This preserves the location of a match in the original text for excerpts and highlighting. No persistent search index, copies of credentials or new files in the workspace are required.

## Reproduce the benchmark

From the repository root, run the following two commands.

~~~sh
scripts/benchmark.sh 10000 search
scripts/benchmark.sh 50000 search
~~~

The smaller fixture has 10,000 tasks, 5,000 notes, 1,000 runs and 24 projects. The larger fixture has 50,000 tasks, 25,000 notes, 5,000 runs and 24 projects. Every fifth task has a Korean title and tags. The notes use repeated Korean and English publishing examples. The release benchmark compares every interactive response to the synchronous result, including order, IDs, excerpts and metadata.

The table gives median milliseconds per in-memory search on one Apple silicon Mac with macOS 26.6.2 and Swift 6.3.2. The earlier matcher from commit `4030055` used three runs per term. The interactive matcher used five. Each sample includes matching, ranking and formatting the results.

| Query | Earlier, 10k tasks | Interactive, 10k tasks | Earlier, 50k tasks | Interactive, 50k tasks |
| --- | ---: | ---: | ---: | ---: |
| prepare | 601.2 | 8.4 | 2,882.5 | 40.6 |
| neverfound | 666.4 | 8.7 | 3,322.6 | 40.5 |
| copies | 250.8 | 6.2 | 1,242.5 | 28.9 |
| 사진 | 1,246.8 | 6.9 | 6,131.0 | 34.8 |
| #사 | 17.1 | 4.1 | 102.3 | 19.4 |
| editor #test1 | 229.8 | 5.9 | 1,207.0 | 28.0 |
| Deliverable | 723.3 | 8.7 | 3,187.6 | 41.5 |

Cold SQLite reads, process startup, the 16 ms typing delay and rendering are outside these measurements. The timings depend on the Mac, background activity and the text being searched. Very long documents or text that needs full Unicode comparison can take substantially longer. Run `scripts/benchmark.sh 10000` for a separate benchmark that measures database reads and refreshes.

## Native keyboard check

A separate offscreen check exercised the real SwiftUI search field and an isolated SQLite database. The optimized test app inserted the full Korean title of one task, sent Return 6 ms later and verified the exact task ID that Daymark opened. The fixture had the same number of records as the benchmark, with typographic punctuation in the note bodies. Timing started with text insertion and stopped when the app selected the task for editing. It excludes app launch, opening the search sheet and drawing the destination editor.

| Synthetic workspace | First search, median of 3 | Repeated search, median of 15 |
| --- | ---: | ---: |
| 10,000 tasks, 5,000 notes, 1,000 runs | 270 ms | 49 ms |
| 50,000 tasks, 25,000 notes, 5,000 runs | 1,122 ms | 106 ms |

The first search in this check had to load every matching record type from SQLite. The check also renamed a task and added one through a second database connection. Both titles resolved to the expected IDs on each run.

These native timings came from a temporary profiling harness. The checked-in `scripts/check-ui.sh` covers the keyboard behavior with small fixtures. Its checks include a quick Return, moving to the second result before search finishes, changing a query after Return, disabling modules, and editing records from a second connection.
