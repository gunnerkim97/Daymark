# Navigation and typing with 10,000 tasks

14 December 2026. I opened Tasks from Dashboard, switched to Library and returned to Dashboard five times. In Tasks I advanced the clock a minute at a time and typed “Calendar” in **Add a task**. This reproduced a pause on each letter even though the visible list stayed the same.

## Measured results

The table shows median elapsed milliseconds across three fresh preview processes per build. Quick entry took 91% less time per character. Reopening Tasks still took about a quarter of a second.

| Action | Samples per build | Before | After |
| --- | ---: | ---: | ---: |
| Type one character in **Add a task** | 24 | 108.6 | 9.8 |
| Advance the clock one minute on Tasks | 15 | 586.7 | 92.5 |
| Open Tasks | 18 | 1002.1 | 238.9 |
| Open Library | 15 | 832.5 | 207.0 |
| Return to Dashboard | 15 | 411.7 | 197.7 |
| First Dashboard layout after loading records | 3 | 351.4 | 272.4 |

The Mac had an Apple M1 Pro, 16 GB of memory, macOS 26.6.2 and Swift 6.3.2. Both builds used the Swift compiler’s optimizer and kept debug preview support. The comparison isolates these changes on the same code revision. Each launch used an invisible 1220 × 832 window, automatic navigation and a new SQLite database with 10,000 synthetic tasks, 5,000 notes and 24 projects. Each note had a written link, two tags and a task. All notes shared one tag, so asking for just two connections could sort thousands of suggestions.

Timing covers a change in the native workspace or field editor, two layout and display passes and a requested 1 ms turn of the event loop. The 125 ms pause between actions is excluded. The initial task and note reads and fixture creation finish before the first timed Dashboard layout. These numbers measure offscreen work. They exclude launch, actual display refresh and the time to save the new task. Scheduling and other work on the Mac can affect the results.

## Changes

- The list keeps one result keyed to the task and project snapshots, filter settings, saved view, sort, locale and local day. The tag menu uses the task snapshot. The board continues to group and order the source records itself.
- **Add a task** edits the parent’s draft through a separate field. Each letter can update that field without asking the whole page for a new list. The sort captures control values once before comparing tasks.
- The Today widget and built-in task tabs use the same date predicates as saved views. Task labels choose which tags fit after the row receives its final width. In a separate experiment, reducing the list to 24 rows had little effect on the minute redraw. Repeated measurements of the visible tags accounted for most of that delay.
- Dashboard, Library and the agent context picker share one note index per workspace. Changing a task leaves the index intact. A changed or removed note invalidates it. The recent-note widget asks for two links. Task and tag suggestions use their existing newest-first order, skipping duplicate and already linked notes.

Filtering with new text still requires a fresh query. Editing a note still requires constructing the graph on its next use.

## Repeat the check

Run from the package root on macOS.

~~~sh
swift build -c debug -Xswiftc -O -j 2 --product Daymark
DAYMARK_EMPTY=1 DAYMARK_BENCH_NAV=1 SKIP_BUILD=1 scripts/preview.sh navigation 1220 832
~~~

The benchmark prints one elapsed time per action. The checked-in version also sends Return after the last sample and verifies the saved title over another database connection. It runs only in the hidden preview with an empty fixture.

For the comparison, use a disposable checkout of commit `fd084e0` with only `Sources/Daymark/Platform/NavigationBench.swift` and its `DAYMARK_BENCH_NAV` branch in `runPreviews()` added to the baseline. Use the same checkout with the performance changes for the second build. Run the pair three times, reversing the order for the middle pair. Group each build’s output by action and take the median. Each launch visits Tasks six times, including the final visit to enter text.

## Correctness and layout

- `make check` passed 401 core tests and the CLI and MCP integration checks. New coverage compares bounded connections to the full ordered result, including duplicate tags and overlapping links.
- `scripts/check-ui.sh` passed 348 native checks in the original fixture set. The added checks cover selection criteria, remaining minutes, midnight, deleted projects, external tag edits and broken written links.
- The Tasks PNGs matched byte for byte at 1220 × 832, 1110 × 770 dark horizontal, 620 × 620 empty, 610 × 555 long text and 735 × 645 long text with the sidebar. Library and Dashboard examples include current timestamps and generated note IDs, which can change the ordering of notes that share a timestamp.
- A separate run on `de5bc54` with the new widget styles and `TZ=America/New_York` passed the task and note checks. A later click in the Backup guide failed at “Full database details lead to Save backup” and was reported separately.
