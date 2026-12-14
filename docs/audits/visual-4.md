# Native design review, round 4

14 December 2026. Independent pass as someone planning a day in a short window, checking a blocked agent and trying to trace a decision back to evidence.

**The biggest finding was a missing row of links in Map.** In one 17 pt range, four of six related items could be unreachable even after scrolling. The fix restores the full diagram and aligns the right edges of several other pages. I verified both lower cards by clicking them in invisible AppKit windows and checking the resulting record IDs.

## Method and scope

I reviewed the working tree based on `0241f6c` with the in-progress Decisions and Planner changes, then incorporated the newer shell and Workspace map from the working tree based on `7b50fc5`. I used a private SwiftPM copy, `swift build -j 3`, the native preview renderer and temporary databases. I made the comparisons before consulting [round 3](visual-3.md). I used Korean content in an English interface. No account, user workspace, calendar or live agent was involved.

Evidence paths below are relative to the ignored local directory `.build/visual-4/.audit/` unless a different directory is named. The earlier views have twelve destinations. Later views include Map. Logs come from debug-only instrumentation in that copy. The check for Replan uses another reviewer’s isolated fixture. It was a visual inspection.

| Native reproduction | Local evidence |
| --- | --- |
| `DAYMARK_RUNS=1 DAYMARK_BRIEF=1 scripts/preview.sh desktop 1220 832` | `desktop/` in light mode with sidebar. |
| Add `DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal DAYMARK_SUMMARY=1` at 1110 × 770 | `night/` including a synthetic worker summary. |
| Add `DAYMARK_LONG=1 DAYMARK_LAYOUT=sidebar` at 735 × 555 | `sidebar/`. Also compare `edge/` at 880 × 725 and `full/` at 1580 × 1130 with automatic navigation. |
| `DAYMARK_EMPTY=1 scripts/preview.sh small 610 555` | `small/` and `refined-empty/`. Compare `compact/` with long titles, pins, active runs and dark mode at the same size. |
| `DAYMARK_RUNS=1 DAYMARK_PAGES=widgets,decisionForm,decisionReview,workerStatus DAYMARK_LAYOUT=horizontal scripts/preview.sh panes 1220 1000` | `panes/` and the updated `polish/`, `polish-dark/` and `refined-live/` captures. |
| `DAYMARK_RUNS=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=workspaceMap scripts/preview.sh map 794 555` | `map-before-794/` and `map-after-794/`. Select the Field journal **project** with Find item when the suggested starting item differs. Repeat at 793, 800, 810, 811 and 885 pt. |

## Highest priority

**P1 resolved.** At 794 × 555 the Map page had 746 pt for its diagram. A traditional 17 pt scroller left only 729 pt inside. The page requested 355 pt of document height for a three-column diagram. The narrower content switched to the stacked diagram, which needed 548 pt. Only 14 pt of scrolling remained below a 341 pt viewport. The two lowest pairs of cards were beyond the document. The issue started at 794 and disappeared at 811. Compare `map-before-793/workspaceMap.png`, `map-before-794/workspaceMap.png` and `map-before-811/workspaceMap.png`.

With `PageScroll` at the diagram boundary, the inner widths at 793, 794, 810 and 811 are 745, 746, 762 and 763 pt. The heights now agree with the diagram choice. See `break.log`, `after.log` and `map-after-794/workspaceMap.png`. Two clicks at each of 794 and 810 opened records 3 and 6 on the first page. This tests the bottom of each column directly. The newer sample starts with a four-link task. I selected Field journal explicitly for the repeat run in `latest-events.log`, which also contains the widget editor checks.

**Tall windows.** The new One step further panel in `latest-map/workspaceMap.png` at 794 × 922 fits all three suggestions. Each card names its intermediate record. The 2 links away tag distinguishes these paths from the direct links above. All thirteen top labels and all three suggestions are readable at 1150 × 1020 in `latest-dark/workspaceMap.png`.

At 794 × 922 I opened each of the three suggested paths from Sketch the opening spread. Choosing Explore at the far end of each path landed on the correct note or task ID. The path in `route-1.png` goes through Studio to Review the print estimate. See `route-0.png`, `route-2.png` and `next-events.log` for the full set.

**P2 resolved.** In `desktop/review.png` the right edge of the scrolling panel sat at x1173 while the actions ended at x1190. The same problem appeared in Agents, Focus and Settings. The measured 952 pt scroll view had a 935 pt document. In `scroll-desktop/review.png` a 969 pt scroll view leaves a 952 pt document and matching 30 pt exterior gutters. Compare `sidebar/tasks.png` and `scroll-sidebar/tasks.png` for the 520 pt inner width. See `emptymatrix.log` and `scroll.log`. Keep this wrapper at the page edge. A nested list needs to keep its scrollbar within its own card.

## Navigation and dashboard

| Finding | Follow-up and evidence |
| --- | --- |
| P2 resolved. Twelve icons alone at 1110 pt made a new workspace hard to learn. | Compare `night/dashboard.png` and `nav-night/dashboard.png`. Grouped destinations progress from icons to stacked labels to inline labels as space allows. The narrowest all-enabled shell fits thirteen destinations with 31 pt minimum widths. The hover and selected backgrounds remain distinct. |
| P2 resolved. At 735 × 555 the scroll boundary cut into the lower module list. | Compare `sidebar/dashboard.png` and `real-map-small/workspaceMap.png`. A 28 pt row plus 1 pt gap fits every module above Settings. A fade hints at the projects below. Maintain these hit areas when adding future modules. |
| P2 resolved. With all modules disabled one active Dashboard tab grew to about half the window, with repeated widget instructions. | Compare `nav-zero/dashboard.png` and `refined-off/dashboard.png`. Capping tabs at 132 pt keeps the active background local to its label. The empty dashboard goes to Open Modules. Hiding every widget while leaving modules enabled retains a direct widget action in `refined-hide/dashboard.png`. |
| P2 resolved. The editor used a button labeled with its current width, so I could not predict which width I would get. | Compare `panes/widgets.png` and `polish/widgets.png`. A Compact / Wide segmented control shows both outcomes. Six whole rows fit above the footer. `polish-dark/widgets.png` covers long pinned titles and `polish-disabled/widgets.png` covers disabled modules. Six clicks verified both widths, repeated selection and independence of Today and Schedule. |
| P2 resolved. The Schedule widget promised to schedule several tasks in one click and then opened one. | Remove all fixture start times and compare `nav-long-flex/dashboard.png`. The link identifies a single task and separates the count of other untimed tasks. `nav-small/planner.png` also distinguishes working hours with a briefcase from What fits with a clock. |

The native event checks in `final-check.log` passed all 51 navigation clicks. Each of thirteen destinations received a click at 610, 950 and 1280 pt with horizontal navigation. I also clicked six destinations at 850 pt with five optional modules enabled and six in the short sidebar at 735 × 555. Every check compared the active module with the intended destination. The fallback menu for a future fourteenth destination was outside this matrix.

## Content and visual hierarchy

**Dashboard and Review.** Preserve the 16 pt gaps and 271 pt card height at 1220 pt. The small landscape anchors Focus without competing with the task names. The selected day has its own color and label. One completion is visibly one sixth of six. The bar heights, plotted values and day initials in `desktop/dashboard.png` support a fast comparison. In `desktop/review.png`, keep the weekly context near the graph and the actionable items in their own panel.

**Briefing and Projects.** With no open tasks, Choose priorities led to an empty list. `refined-empty/briefing.png` and `refined-empty/briefEditor.png` now let me add a task or write one sentence. Compare `small/briefing.png`. In `refined-empty/projects.png` the two setup buttons sit directly below the explanation in the center of the card. The project's date bands and milestone markers in `desktop/projects.png` communicate the timeline independently of color.

**Workers.** In `panes/workerStatus.png`, the Codex card without a model identifier raised its footer by about 18 pt, leaving a conspicuous gap beside the next card. `refined-live/workerStatus.png` uses a neutral Model unknown tag. Long model identifiers keep the suffix through middle truncation with the full value in help. Keep the latest update, provider, model and review action in separate regions. A task title should appear once for a group working on the same task.

**Decisions and Library.** The topic, decision, reasons and evidence have distinct reading levels in `desktop/decisions.png`, `sidebar/decisions.png` and `panes/decisionReview.png`. The chosen version in History originally looked unavailable. Compare the accent version label and checkmark in `latest-map/decisions.png`. The updated code adds the selected accessibility trait. The narrow Library reader and link map keep context close to the selected source. Continue using small type tags and one clear title on Map, with the relationship on its own line.

## Remaining improvements

| Priority | Reproduction and recommendation |
| --- | --- |
| P2 | Enable only Briefing, Focus and Review. `refined-notasks/briefing.png` promises deadlines, blocked work and agent requests under Needs attention. None of their modules are enabled. Hide this panel when every source is off, or name the enabled sources only. |
| P2 | With open tasks and no priorities, the dashboard link Choose priorities routes to the Briefing page, where the same choice must be made again. Open the editor from that action or call the link Open briefing. Keep the pending count separately actionable. |
| P2 | In `.build/recover-day/.audit/pick/repair.png`, three blocks are selected, two will move and one cannot fit by its deadline. The source and proposed times, overdue tags and exception text are clear. Change the compact summary to “2 will move” and “1 stays put” so a rushed reader can predict the result before Review. Preserve the deadline reason on the affected row. |
| P3 | The green As cited badge in Decisions compares a saved note’s title, text and source URL. Add that scope to the help text. A reader could interpret a checkmark as verification of the external article itself. |
| P3 | At 735 × 555, Active projects may be the last visible heading. A small count beside it when projects exist could make the scrollable list easier to discover. Keep the plus action separate. |

These tests used inactive offscreen content views. AppKit dims some native controls in that context. I did not evaluate foreground keyboard focus, live Korean text composition, VoiceOver speech, real sheet placement on a short display or alternate system scrollbar settings. The event checks cover the specified controls only.
