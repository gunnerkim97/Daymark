# Native design review, round 6

14 December 2026. I worked like a bilingual editor with a small Mac window and little patience for reaching for a mouse. I wanted to find a Korean task, compare its workers, make time for it and check the references before agreeing to a deadline.

**The most serious problem was acting on a different task from the one I highlighted.** A second issue could put the right task on the wrong date. Both reproduced in invisible native windows with temporary databases.

## Search and keyboard actions

1. Save two tasks named **검토 샘플 A** and **검토 샘플 B**. Search Tasks for **검토 샘플**. With B highlighted first, press **↓**, **⌘J**, **Esc**, **⌘J**, **F**.
2. Check the task selected in Focus. The clock should remain stopped. Repeat with another matching task added while Actions is open.

The original shortcut held on to B even after the highlight reached A. Reading the highlighted entry at keypress fixed all six trials. Four used delays of 0, 8, 40 and 250 ms before ⌘J. Two repeated the 0 and 250 ms tests with a third matching task inserted by a second writer. The action panel also refreshes its shortcuts after an external edit. The first keypress warns about the change. A second keypress can act on the revised item.

A two-line Korean title and eleven actions filled the 570 × 440 pt panel and cut off both the Escape hint and change warning. Six rows now use 36 pt cards and 5 pt gaps. Five rows keep 42 pt cards and 8 pt gaps. The selected record, status tags, action symbols and keycaps remain visually separate. I used a temporary eleventh action first, then repeated the layout check with **Task bookmark** in the staged app.

## Navigation with fifteen destinations

I placed a temporary **Habits** destination after Forecast in the first group and before Settings in the registry. All fifteen tab centers reached the correct destination at 610, 627, 992, 1453 and 2100 pt, for 75 native clicks. I also checked the gutters and spacing at 611, 626, 991, 993, 1452 and 1454 pt.

| Window geometry | Observation |
| --- | --- |
| 610–626 pt wide | The toolbar previously collapsed to **Go to**. At 610 pt the revised row fits all fifteen symbols, with 27.87 pt controls, 2 pt gaps and a 14 pt right inset. |
| 991 / 992 / 993 pt wide | Symbols switch to stacked titles at 992 pt on this Mac. |
| 1452 / 1453 / 1454 pt wide | Titles move beside symbols at 1453 pt. Neither change overlaps hit areas. |
| 555 pt high | The last workspace item, Map, clears the fade above Settings. |
| 692 / 693 pt high | Growing the window by 1 pt previously hid the selected Map. Compact spacing now continues through 741 pt. Map stays visible at 741, 742 and 743 pt. |

The labels in the View menu keep their original numbered shortcuts. Hovering over a numbered destination in either navigation layout now shows the same key. This matters when the visible order differs from the registry, for example **⌘6** opens Library.

I checked the first two rows of dashboard cards with long titles. Their second row grew from one to two cards at 771 pt with a sidebar, then from two to three at 890 pt and from three to four at 1188 pt with horizontal navigation. I also measured 1 pt on either side of each breakpoint. The card edges stayed aligned.

## Choosing an opening

| Reproduction | Result after the change |
| --- | --- |
| Open a 10-minute task at 16:05 on a day with nine gaps. | The selected ninth row, its **Same start** tag and the time bar are in view immediately. **⌥↑** three times reaches the sixth row. **⌥↓** also advances on repeated presses. |
| Choose the next day when both days offer 09:00, then press Return. | The draft uses the newly selected date. Previously the unchanged button label could leave Return tied to the original date. |
| Choose a Tuesday opening. From a second connection book the entire shift, refresh and press Return. | Tuesday stays selected and the draft stays unchanged. Previously Return could choose Wednesday at 09:00. A partial conflict offers **Refresh openings** for the selected day. |

The original task, notes and tags remain intact until the editor saves. The checks include a minute adjustment and a concurrent conflict.

## Forecast and workers

At 610 × 555, **Try a task** showed a green opening and **Draft task** while the warning about six unresolved tasks sat below the visible area. An amber count beside **Can this fit?** now opens the matching review list. I followed the count to the original held task. I checked a forced sidebar at 735 pt and compared 955, 956 and 957 pt horizontal windows across the split-view transition.

For Gemini CLI, the sample rows for Neon and Carbon opened their own timing samples. The completed, failed and all-runs counts led to the corresponding groups. I checked the history view at 520 pt of usable width and 1 pt either side of its 570 and 620 pt thresholds. A long connection name keeps its beginning and end so distinguishing suffixes survive truncation. A measured 119.99 seconds previously appeared as **1m 60s**. Rounding before splitting into minutes now gives **2m 0s**.

## Link and citation review

The two Korean notes with identical titles are easiest to distinguish by their excerpts and short IDs. The chooser retains both, plus separate origin and tag labels. The confirmation card shows the affected text, number of uses and destination before saving. In the citation sheet, the marker inside its surrounding sentence and the unresolved counter both identify what needs attention. I checked these views with light and dark appearances and Korean date formatting.

## Scope and evidence

On staged tree `f6a74af` with the fixes, I removed the layout probes before running the complete suite. All 400 core methods, the CLI and MCP suites and 344 native assertions passed. I rendered all fourteen pages at 1220 × 832, dark horizontal navigation at 1110 × 770 and an empty 620 × 620 workspace.

A second checkout at `503f979` included the actual Habits page and task bookmarks. With a 610 × 555 window the fifteen symbols, all eleven task actions and the footer fit. The line chart makes Forecast distinguishable from Review. At 735 × 555, Map is visible directly above Settings. The Korean bookmark places the next action, checklist step, timing, linked notes, research and updated run in separate rows, with a control to expand long instructions.

The second checkout passed all 411 core methods and the CLI and MCP suites, including Habits and bookmarks. Its native run passed 258 assertions before an outdated test click missed **Full database** in the backup guide. Adding portable categories moved the row. The updated test collapses the JSON section before choosing **Full database**. This audit ended before a rerun of that change.

The thresholds above reflect system text measurements on the test Mac. The Korean locale applied only to the preview process. The event checks used synthetic key and mouse events in hidden AppKit windows. They did not exercise a hardware keyboard, live Korean input composition, VoiceOver or a signed-in provider.

Local evidence under `.build/customer6/.audit/` includes `race.log` and `race-after.log`, `elevenBefore/` and `elevenAfter/`, `nav-before.log` and `nav-after.log`, `side-before/` and `side-after/`, `beforeLate.png` and `currentLate.png`, `forecast-after-610/`, `history-after/` and `koKR/`. The second checkout’s captures are in `.build/customer6/latest/.audit/`, including `latest-610/`, `sidebar-555/`, `bookmarks/` and `korean/`. These are disposable files from the isolated build.
