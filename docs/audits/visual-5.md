# Native design review, round 5

14 December 2026. I tried two scenarios using an isolated copy of the app. As a new Mac user, could I switch task views, find a feature in Help and tell which actions save work? As a bilingual editor, could I distinguish Korean titles, skim long articles and compare two workers without losing their identities?

**The highest impact fix was making the Task board command reliable.** After switching from Board to List the screen changed, but Daymark still recorded Board as the destination. Asking for Board again could leave me stranded in List.

## What changed

### Tasks

1. From Dashboard, open **Task board** with ⌘K. Click **List**. Ask for **Task board** again.
2. Choose a saved view, clear it and pick a project. Switch back to List. Check that the project is still selected.

The selected layout now follows the task destination. I reproduced the first failure with a native List click and the same route used by the command. Compare `before-check/step3.png` and `board4-check/step3.png`. The rerun also checked project and saved view IDs. Opening a stage draft left the database unchanged. Completing a card and undoing restored its stage and schedule.

At 1220 × 832 the sidebar leaves 952 pt for cards. Four 229 pt columns fit with 12 pt gaps. The previous cutoff left Done offscreen. Compare `before-base/taskBoard.png` at 1230 pt with `board3/taskBoard.png` at 1220 pt. The long task separates project, priority, progress, deadline and tags. Two explicit tags and a +3 indicator account for all five. In `board3-edge/taskBoard.png` the **Jump to** label identifies the narrow layout’s shortcuts. In `board1-empty/taskBoard.png` the first empty column offers **Add a task**.

### Reading

With horizontal navigation, the reader changes from one pane at 742 pt to two at 743 pt. In the latter, a Korean headline filled eleven lines. The source and **Mark read** fell below the visible area. Compare `edge-743/reading.png` and `read1-edge/reading.png` at 743 × 640. Both actions are visible after limiting the initial title to three lines and description to four. Each offers its own expansion button only when text overflows. Short English text needs neither control in `read1-short/reading.png`.

Native clicks expanded the title, then the description. The article remained unread until ⇧⌘U. See `read-check1/start.png`, `title.png` and `both.png` in that directory.

### Help, playbooks and agents

**Daymark Guide** gained searchable examples for Task board, Meetings, Playbooks, Compare and Reading list. Previous and Next keep the selected guide visible. The demo and instructions share one column above the button that opens the real feature. I checked six searches, including Mini Focus, and exercised the five destinations. Practice left the task, note, playbook, reading receipt and run tables empty. With Library off, the Reading guide opened Modules and preserved the disabled state. See `guide2/`, `guide2-dark/` and `guide-check1.log`.

In a second pass, searching for “Map” led to Library. “Review” matched wording in other instructions. Exact topic names now lead the results. Briefing, Forecast, Review and Map bring the guide to 19 topics. Each exercise uses the same calculations as its page. I clicked all four examples and their destinations, then checked that daily priorities and reflections remained empty. See `.build/visual-5/more/.audit/final/`, `final-dark/` and `final-events/`. A few useful results from these clicks follow.

| Example | Action | Result |
| --- | --- | --- |
| Briefing | Mark an alert reviewed | Pending changes from one to zero. The task stays open. |
| Forecast | Change 90 minutes to 60 | A 90-minute total contains two smaller gaps. Only the shorter request fits, starting at 11:00. |
| Review | Select Yesterday | A task planned yesterday and finished today counts as zero completions yesterday and one today. |
| Map | Start from Task | The example reverses the direction from “Contains task” to “In project” without shifting the card edges. |

An empty playbook read “I have Minutes minutes.” The new prompt highlights **[Minutes]** and **[Goal]** where the inputs belong. A **2 to fill** badge counts distinct inputs, even though Minutes appears twice. Compare `before-dark/playbookEmpty.png` and `board3/playbookEmpty.png`.

## Other observations

| Surface | What to preserve |
| --- | --- |
| Dashboard, Planner and Settings | The Schedule heading and rail opened the intended day. At 734 pt the calendar and Unscheduled tray share top and bottom edges. The project sits below each tray title. Module switches and Dashboard checkboxes occupy separate rows. See `edge-734/planner.png` and `edge-734/settings.png`. |
| Comparisons | At 622 pt the two cards align headings, metadata and passage controls. Each worker has a letter, role, Gemini CLI tag, Neon or Carbon model ID and token count. The name now keeps both ends, retaining “담당 디렉터” in the narrow column. Compare `edge-622/comparison.png` and `names-edge/comparison.png`. At 621 pt the cards stack. |
| Mini Focus | The full panel keeps the countdown, current step and timer actions in separate bands. The timer-only view retains pause and expand. The full task title remains available in help. See `.build/frozen/.audit/mini2/` and `mini3/`. |
| Meeting preparation | Checkmarks identify selected counts in the tabs. The editable question has its own field. A consistent time column aligns the agenda prompts. See `.build/meeting-prep/.audit/refine-dark/`. |

## Method

Evidence paths are relative to the ignored local folder `.build/visual-5/.audit/` unless otherwise indicated. I inspected light, dark, empty and populated previews with Korean and English content between 610 × 555 and 1230 × 850, plus selected layout boundaries. Mini Focus and meeting preparation used separate hidden previews. The first snapshot had thirteen destinations. The follow-up included Forecast.

The first snapshot passed `make check` with 352 core test methods and the CLI suite. The complete offscreen run passed 222 native assertions. See `accept.log`. The second snapshot passed 23 focused Guide checks in `.build/visual-5/more/.audit/final-events.log`.

~~~sh
DAYMARK_RUNS=1 DAYMARK_LONG=1 DAYMARK_DARK=1 DAYMARK_PAGES=taskBoard,playbookEmpty scripts/preview.sh board 1220 832
DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=reading,planner,settings scripts/preview.sh reader 743 640
DAYMARK_RUNS=1 DAYMARK_LONG=1 DAYMARK_PAGES=comparison scripts/preview.sh answers 622 640
DAYMARK_EMPTY=1 DAYMARK_PAGES=guideBoard,guideRead,guideMeetings,guideBooks,guideCompare scripts/preview.sh help 610 555
DAYMARK_DARK=1 DAYMARK_PAGES=guideBriefing,guideForecast,guideReview,guideMap scripts/preview.sh workspace 610 555
~~~

These are developer walkthroughs with offscreen AppKit views, synthetic events and temporary SQLite databases. Native controls can appear dimmed in inactive windows. Foreground focus, live Korean composition, VoiceOver speech, sheet placement and pointer dragging remain unverified. No account, live calendar or external model was involved.
