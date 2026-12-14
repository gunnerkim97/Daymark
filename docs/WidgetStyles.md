# Choose a dashboard widget style

A widget can show a different part of the same module. For example, keep a month on the dashboard while you plan the day in Planner. You can switch back to today's Schedule without changing any tasks.

![Six widget styles on a Daymark dashboard with example work](images/widget-styles.png)

[See the same widgets in dark mode with horizontal navigation](images/widget-styles-dark.png)

## Preview a change

1. In Dashboard, select **Edit widgets** in the toolbar. Choose the size button on a card or press **⌘E** and select **Preview…** next to a module. You can also Control-click a widget title and choose **Preview sizes…**.
2. Choose a view and try the available [sizes](WidgetSizes.md). The preview uses your workspace. Its controls are inert, so a click in the preview cannot complete work, open a site or mark a headline read.
3. Keep **Show on dashboard** checked to use the widget now. Choose **Apply** or press Return. Escape discards the draft.
4. Use **Undo** in Edit widgets or the dashboard while the offer is visible. To switch back later, choose the first view.

![Preview sizes and widget views](images/widget-size-choices.png)

To keep both views, choose **Tall** or **Large**. To place them separately, select the plus button on the module’s row in **Choose widgets**. For keyboard access, **Settings → Modules → Edit widgets…** includes controls for preview, size, position and visibility.

## What to choose

| Module | First style | Another way to work |
| --- | --- | --- |
| Tasks | Today | **[Task board](TaskBoard.md)** shows open work across days. Select To do, In progress or On hold. The estimate covers the whole stage. Use the arrows to see more tasks, choose a name to edit it or use Add to start a draft in the selected stage. |
| Planner | Schedule | **[Month](Planner.md)** underlines days with time blocks, flexible tasks or open deadlines. The warning symbol marks an overlap. Use the arrows to browse and select any date, including an empty one, to open it in Planner. At wide widths, Days to review puts overlaps first, followed by deadlines. |
| Before I start | Today’s tasks with checks | **[Upcoming checks](Before.md)** opens any date in the next seven days to show matching tasks, including tasks due that day. |
| Return windows | Next return | **[Saved windows](ReturnWindows.md)** opens the next three pairs by their return tasks, with a separate count for all windows. |
| Days together | Shared break | **[Pinned breaks](DaysTogether.md)** compares leave days per person and displaced work for two dates. Select a date to review its tasks and deadlines. |
| Plan B | Shared starts | **[Saved comparisons](PlanB.md)** opens an individual decision or the full list. Choose a first action to inspect all its completion schedules. |
| Waiting on whom? | Team handoffs | **[Delivery reports](Waiting.md)** opens pending reports, stale receipts or tickets awaiting a response. |
| Dispatch | Next stop | **[Trips](Dispatch.md)** opens a saved itinerary by its departure date. The total opens the searchable trip list. |
| Decision updates | To tell | **[Waiting for replies](DecisionUpdates.md)** opens the decisions whose latest version has been shared without acknowledgment. |
| Bilingual figures | Saved comparisons with separate counts for differences and missing matches | **[Figure queue](BilingualFigures.md)** opens an exact pair or unpaired figure in the current revision. |
| Check the brief | Missing requirements | **[Ready to check](BriefReview.md)** opens passages linked to requirements that still need personal review. |
| Paper return | Printed checklists | **[Paper receipts](PaperReturn.md)** opens the exact group of tasks confirmed from a paper sheet. |
| Agents | Live runs | **[Model usage](Usage.md)** compares the three largest shares of reported tokens in the last seven local days. Choose a model to expand its runs. The heading opens the full model breakdown. The total opens Activity. |
| Blind trials | Review queue | **[Trial results](Trials.md#keep-the-queue-and-results-on-the-dashboard)** shows the latest revealed trial. Select **Wins**, **Losses** or **Ties** to inspect the matching cases. Glance shows **Challenger losses**. |
| Library | Recent notes | **[Decisions](Decisions.md)** shows the latest version per topic. Choose Review due for current decisions due today or earlier. Open a choice to see its evidence and history. |
| Routines | Schedules | **[Reading list](ReadingQueue.md)** shows unread entries from local digests. Feeds and Stars filter the unread entries by source. Select a title to read the saved excerpt. The separate checkmark marks that occurrence read and offers Undo. |
| Review | Last 7 days | **[Estimates](TimeEstimates.md)** compares estimates with logged time on completed tasks with a recording. The badge shows coverage. Select either bar to inspect the time log. |
| Focus | Focus | **Session notes** lets you add or revisit a note from a finished work session. Breaks stay out of the list. |
| Habits | Habits | **Habit history** opens the selected day for a habit. A check marks a goal met and a half circle means progress. |
| Goals | Goals | **Goal measures** compares the first active goal’s current values with their targets. |
| Forecast | Forecast | **Longest openings** compares each day’s total free time with the longest continuous opening. |
| Projects | Projects | **Milestones** opens the chosen project at an upcoming or overdue checkpoint. |
| Memory | Recent claims and review counts | **[Briefing history](Memory.md)** compares selected tokens with all indexed excerpts and opens the exact evidence behind a retrieval. |
| Watchlist | Changes to review | **[Follow-up tasks](Watchlist.md)** opens the task or the exact change that led to it. Requires Tasks. |
| Workshop | Recipes ready to review | **[Workshop results](Workshop.md)** opens an approved batch or a task created by it. Requires Library and Tasks. |
| File claims | Overlapping requests | **[File owners](FileClaims.md)** opens the worker responsible for a set of paths. |
| Research | Research | **Highlights** shows recent passages and opens the source or its question if the source is gone. |

Decisions and Reading list show up to three matches. The widget title always opens the full page. Reading list requires Library. Estimates requires Tasks and Focus. If a related module is turned off, the card falls back to its first style until the module is enabled again.

The model chart includes only Daymark runs. A metered run supplied both input and output. An unavailable total uses a dash, while a reported zero stays zero. Imported session files remain separate. The time comparison uses current task estimates and recorded sessions through the end of the period. Missing work can make a total look low. Both widgets work locally.

## Keep a layout for later

Open **Dashboard layouts** and choose **Save layout as…**. A named layout remembers both views, positions, sizes, visibility and [pinned cards](Pins.md). Try **Board and calendar** for a starting point with progress, the month and model usage. Changing a main widget leaves its individual pins alone.

The current layout and named layouts live in the local database. A [full database backup](Portability.md) preserves them. Widget style preferences store only module and style keys. They contain no copies of task titles, article text or model output.

## Check the same data

The [CLI](CLI.md) reads the same workspace. These examples leave records unchanged. Planner's optional Apple Calendar overlay stays on the Mac app.

~~~sh
daymarkctl task list --status doing
daymarkctl plan day --day tomorrow
daymarkctl usage report --days 7
daymarkctl decision list --view due
daymarkctl reading list --view unread --provider githubStars
daymarkctl review estimates --days 7
~~~

## For contributors

Follow the [module guide](Platform.md). Add a stable DashboardStyle key in WidgetStyle.swift, an allowed module, a short explanation, a live view and a title route. Keep dependency checks in Preferences.styles. WidgetProjection derives a view from immutable inputs off the main actor, accepts only the current result and reuses it during resize. The editor draws the same views as [SwiftUI Canvas symbols](https://developer.apple.com/documentation/swiftui/canvas) so they stay noninteractive. Preserve a useful text explanation for VoiceOver.

The design draws on [Apple’s guidance on focused widget interactions](https://developer.apple.com/design/human-interface-guidelines/widgets), the [Mac widget shortcut menu](https://support.apple.com/guide/mac-help/add-and-customize-widgets-mchl52be5da5/mac), [Google Calendar’s choice of schedule and month](https://support.google.com/calendar/answer/10249848?hl=en-au) and [Todoist’s configurable task and productivity widgets](https://www.todoist.com/help/todoist/features/use-a-todoist-widget-on-your-android-device-632pZA).

Use the offscreen renderer with its disposable examples. DAYMARK_STYLE_WIDTH accepts compact or wide. Add DAYMARK_LONG=1 for long Korean labels or DAYMARK_EMPTY=1 for a fresh workspace.

~~~sh
DAYMARK_STYLES=1 DAYMARK_STYLE_WIDTH=compact DAYMARK_RUNS=1 DAYMARK_PAGES=dashboard,widgets scripts/preview.sh styles 1340 686
DAYMARK_STYLES=1 DAYMARK_STYLE_WIDTH=wide DAYMARK_DARK=1 DAYMARK_PAGES=styleTasks,stylePlanner,styleAgents,styleReview,styleLibrary,styleRoutines scripts/preview.sh choices
scripts/check-ui.sh
~~~
