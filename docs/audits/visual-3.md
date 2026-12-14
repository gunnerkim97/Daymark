# Native design review, round 3

14 December 2026. Independent desktop and bilingual review.

The first-use calendar, Focus landscape, linked-note map and Projects timeline give Daymark a recognizable identity. Keep those. The most valuable changes make it easier to see **which task needs attention**, **who is working on it** and **what will happen if I choose this control**.

## Evidence

I used `scripts/preview.sh` in a private SwiftPM mirror with disposable records. The first snapshot used the working tree based on `335a1fb`. A second snapshot took in changes based on `73f4514`. Final comparisons used `645c172`. I tested layout using native views and inspected SwiftUI and AppKit code for routing and shortcuts. The screenshots show content views at 1×. AppKit dims some native controls in inactive windows. Calendar and file actions are disabled in the renderer by design. The audit covers Korean content in an English interface. Live input method behavior, foreground focus, VoiceOver and screen-edge sheet placement need separate interaction tests.

All evidence paths below start in `.build/director3/.audit/`. These are local, ignored files. Directories starting with `proof` contain **alternative native renders** from the isolated copy. Directories starting with `iteration` and `current` show the second and third snapshots, respectively. For the custom states I selected an existing route or sheet and initialized its state in that copy. I used no live accounts, calendars, servers or model calls.

| Reproduction | Local evidence |
| --- | --- |
| `DAYMARK_RUNS=1 scripts/preview.sh desktop 1220 832` | `desktop/` with a 208 pt sidebar. `tall/` uses 1220 × 1470 to show the complete grid. |
| `DAYMARK_RUNS=1 DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal scripts/preview.sh dark 1110 770` | `dark/` and `darklong/` at 1242 × 1120 with Korean text and all navigation labels. |
| `DAYMARK_LAYOUT=sidebar DAYMARK_LONG=1 DAYMARK_RUNS=1 scripts/preview.sh narrow 735 675` | `narrow/` uses 520 pt of page width. `mini/` uses automatic navigation at 610 × 555. `empty/` uses `DAYMARK_EMPTY=1` at that same size. |
| `DAYMARK_RUNS=1 DAYMARK_PAGES=dashboard,focus,review,projects,library,research,agents,settings scripts/preview.sh wide 1728 1117` | `wide/`. Also compare `collapsed/` at 925 × 700 with the sidebar hidden. |
| Long task, one running, one blocked and three completed runs | `grid879/`, `grid880/`, `grid1097/`, `grid1098/`, `grid1395/`, `grid1396/` show the adjacent navigation and grid widths. |
| `DAYMARK_LONG=1 DAYMARK_RUNS=1 DAYMARK_PAGES=finder,findTags,captureKorean,editor,meeting,gemini,composer,answer,graph,paths,triage scripts/preview.sh details 1220 832` | `details/` also includes custom preselected routes. `extras/` and `extrasDark/` include Usage, hooks and connection views. |

Final comparisons used `DAYMARK_RUNS=1 DAYMARK_LONG=1` with `current/` at 1220 × 832, `currentDark/` horizontal at 1110 × 1075, `currentGrid/` at 1098 × 1320 and `currentMini/` with sidebar at 735 × 620. The `currentLabels/` and `currentLeast/` fixtures add a long Korean connection alias and model ID at 735 × 1260 and 610 × 555. The split preview uses an eligible one-time task. For `currentZero/` I initialized the selected day in the chart to December 10.

Severity P1 means the view can mislead a decision or hide important information. P2 means avoidable friction. P3 covers finishing details.

## Main window

| Severity | Observation and proposed change |
| --- | --- |
| P2 | The sidebar layout in `desktop/dashboard.png` sets the benchmark. Content runs from x238 to x1190, leaving 30 pt on each side after the sidebar. In `desktop/agents.png`, `desktop/focus.png`, `desktop/review.png` and `desktop/settings.png` overflowing panels end at x1173. The same 17 pt difference appears in `narrow/tasks.png`. Check the native scroller's reserved width. Give the page toolbar and scrolled document a shared trailing edge where a gutter is present. Check both scrollbar settings before moving anything globally. |
| P2 | In `wide/focus.png`, `wide/review.png` and `wide/settings.png`, the shell actions reach x1698 but the bounded bodies end around x1298 or x1198. Bound the title, actions and body together on these pages. At a 1200 pt content width, try Focus history beside the timer and Review details beside its chart. Retain the three columns and aligned row actions from `current/settings.png`. Keep the centered reader in `wide/library.png`. It protects line length while retaining context. |
| P2 | `collapsed/dashboard.png` gives a full strip to the sidebar reveal button alone. Add a compact page menu beside it for people working with navigation hidden. Group enabled pages as in the sidebar and show assigned command numbers. |
| P3 | At desktop size the Settings picker sits about 6 pt above the usual toolbar center at y97. Use the same `ModuleToolbar` height. In `disabled/settings.png`, colorful previews and gray checked widget controls read as a contradiction. Quiet the preview and use “Hidden while off” with a help hint that remembers the previous choice. The disabled modules do disappear from `disabled/dashboard.png`. |

## Dashboard and project timeline

The dashboard changes navigation between 879 and 880 pt, then moves from two to three columns between 1097 and 1098 pt and three to four between 1395 and 1396 pt. I found no overlapping panels at those steps. The nominal card height is 271 pt with 16 pt gutters. The smallest automatic layout fits two columns. The narrow forced sidebar leaves 520 pt for one.

| Severity | Observation and proposed change |
| --- | --- |
| P1 resolved for this pair | `grid1098/dashboard.png` and `darklong/dashboard.png` repeated the Korean task title twice. In `currentGrid/dashboard.png`, one two-line heading anchors both runs. The reviewer’s specific question about the ferry operator is visible. `AgentsWidget.sharedTask` requires all current runs to have the same task. Test adding a third unrelated run. Group the first pair when adjacent and preserve individual run targets. |
| Resolved | Compare `tall/dashboard.png`, `grid1098/dashboard.png` and `currentGrid/dashboard.png`. The Research card uses the spare space for two actual unread sources. The reader gets the question and source identity. In Projects, the new 57 pt top-aligned next-task area keeps all three tiles and dividers aligned even with the longer Korean title. |
| P2 | Compare `grid1395/dashboard.png` with `grid1396/dashboard.png`. The wider frame can demote the Projects progress rings to sparse rows while Routines expands. Preserve small progress glyphs in the row variant. Spend extra Routines width on the actual cadence. The two-week timeline in `desktop/projects.png` and the one-week scale in `mini/projects.png` both keep date labels legible. Pull the button in `empty/projects.png` into the explanatory stack. |
| P3 | The Agents first-use prompt in `first/dashboard.png` sits approximately 12 pt below neighbors with footers. Put Add connection on the common footer line. In `details/arrange.png` and `details/widgets.png`, a width icon or current width alone leaves the result of the command unclear. Offer explicit Compact and Wide choices with selection state. |

## Agents, connections and usage

| Severity | Observation and proposed change |
| --- | --- |
| P1 resolved | In `desktop/agents.png` a completed row read “31 min, 0 sec” while `details/answer.png` gave a duration of 45 seconds. `currentDark/agents.png` now clearly says “Updated 31 min. ago”, labels the run count and shows a link for the task. Keep the role and connection tags and the result reader's headings, numbered steps and table. |
| P1 resolved | `extras/usage.png` gave zero days a visible minimum bar and disabled their buttons. `currentZero/usage.png` shows zero height, a visible selected column, date, “0 runs” and a way to clear it. The empty breakdown still says “No runs in this period”. Prefer “No runs on Dec 10” and “Show all days” for a one-day filter inside a populated week. |
| Resolved | Three profiles formerly pushed hook setup below the fold in `details/profileList.png`. In `current/profileList.png` the next panel starts at y338 instead of y459. The tint and provider label disambiguate a local alias. Hook setup and the Keychain notice now fit. In `current/gemini.png` and `current/carbon.png` the choices stay still as selection changes and the visible IDs agree with the selected names. These are editor states only. |
| P2 | `currentMini/profileList.png` fits ordinary names. In `currentLabels/profileList.png` the alias and model truncate together. Middle-truncate long model IDs so version suffixes survive. Include the full alias, destination and model in help and the accessibility value. Use one provider name for “Custom API” and “OpenAI-compatible” across the empty state and picker. |
| P2 | `wide/agents.png` puts status hundreds of points from its summary. Try grouping the status and age just beyond a bounded text column on wide displays. Preserve the context choices, destination warning and request preview in `details/composer.png`. |

## Tasks, meetings and calendar

| Severity | Observation and proposed change |
| --- | --- |
| P1 | In `currentLabels/split.png`, a 135-minute task split three ways loses the final character of “승인” in every editable row. The abbreviated source title cannot disambiguate it. Give the `TaskDivisionSheet` title fields a vertical axis, one to two lines and fixed vertical sizing in the existing scroll container. Add full-title help. Compare `currentSplit/split.png` for the short English case. |
| P2 | `currentMini/tasks.png` clips both the project and Korean task while reserving separate date and deadline columns. At this width give the deadline first place in the metadata row, preserve the two-line task title and collapse low-priority tags first. Keep the existing “Medium priority” help and accessibility label for “!!”. `current/captureKorean.png` separates the parsed facts well. Prefer “Weekly on Mon” for the input “매주 월요일”. |
| P2 | In `details/triage.png` only the top of the second tag row fits. Use an expandable tag count. Keep the fixed decision bar with keyboard hints. `details/editor.png` and `details/batchReview.png` exceed the 555 pt minimum window height. Verify the footer and default action on a short display. These isolated sheet renders cannot establish screen clipping. |
| P1 resolved | Compare `details/meetingActions.png` with `current/meetingActions.png`. The 19 pt wrapping title shows the entire Korean name and all three owners fit above the action bar. `current/meetingReview.png` identifies the existing task separately from the proposed deadline. `current/meetingLinks.png` separates tags, context task and related notes cleanly. |
| P1 resolved, P2 remaining | In `month/planner.png` Monday showed a finished task with four others hidden. At 1× two vertical rules disappeared. `iterationMonth/planner.png` restores the lines, first open item and “+4 more”. The count displaces booked time. Try stacking both in taller cells as in `proofMonth/planner.png`. `iterationWeek/planner.png` gives the 50-minute event two lines. Keep the permission and scope explanations in `details/calendarSheet.png` and `mini/calendarPrefs.png`. |
| P3 | `iteration/fit.png` shows the chosen gap, task duration and proposed end separately. Label the meaning of the highlighted segment in help or accessibility text. `iteration/fitToday.png` offers the next useful action after working hours. |

## Research, routines, notes and keyboard use

**P2.** In `desktop/research.png`, the tiny gray Gemini CLI label under “Runs using these sources” is harder to read than the neighboring status. Reuse the provider tag from the Agents page, aligned with status. In `desktop/routines.png`, place the cadence tag in a column between the routine name and controls at desktop size. Keep the stacked arrangement on narrow screens and leave the time zone visible.

**P3.** In `desktop/focus.png` and `wide/focus.png`, the history rows give a destructive icon the same repeated visual weight as the activity. Group the log by day, keep a separate delete target and increase its emphasis on row hover or keyboard focus. In `desktop/review.png` preserve the proportional scale. Monday’s single completion draws a 15 pt bar and Wednesday’s six draw 93 pt.

**P2.** `current/finder.png`, `details/findKR.png` and `details/findTags.png` distinguish the matched text, result type and selection well. `CommandPalette` binds the highlighted row to the arrow keys. Add the selected accessibility trait and a quiet “↑ ↓ Choose    ↩ Open” footer. Include Recall in the keyboard guide shown in `iteration/shortcuts.png` when the module is enabled.

**P2.** The palette and `details/paths.png` show literal wiki brackets where `iteration/library.png` shows link text. Reuse display-only link formatting in these previews, preserving search rank and destination IDs. In `current/recall.png` keep the exact citation and UTF-16 offsets intact. Label results as direct matches so “1 passage” makes sense next to a second linked card. Keep the separate linked-context region, line badges and warm highlight. The source editor in `details/noteEditor.png` and the centered map with its text alternative in `details/graph.png` both read clearly.

**Verified navigation.** At 1110 pt `dark/agents.png` collapsed all titles. `currentDark/agents.png` fits all eleven with measured widths. `currentLeast/agents.png` still has evenly spaced icon targets at 610 pt. Check keyboard traversal with the sidebar hidden, focus restoration after a sheet and Korean composition before assigning Return to a primary action.
