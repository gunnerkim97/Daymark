# Planner

The Schedule widget and Planner use the same task records and the Mac’s current calendar. The widget shows today’s booked time, a line at the current minute and up to three unfinished blocks still ahead or in progress. After the last block it shows the last three. Open the rail to see the day. Open a row to edit that task. An amber symbol marks an overlap or a missed deadline.

Use the circular clock button for [Return windows](ReturnWindows.md) to reserve two short visits around a wait and see whether you can get back in time. Use the sun button to open [Days together](DaysTogether.md) from the selected date and compare breaks against your work.

When an event could happen at two or three different times, [Plan B](PlanB.md) finds tasks you can start before you know the outcome.

## Plan by hand

To check room for a new commitment after upcoming deadlines, try [Forecast](Forecast.md). To spread a long task over several days, [split it into parts](TaskDivision.md). To choose one task that fits a free opening, press **⇧⌘F** for [What fits?](WhatFits.md).

- Use the arrows to move through days, weeks or months. Click the month name to pick a date or **Today** to return to the current day. A day in the month or week view opens its timeline.
- Click an empty time on a timeline to make a task there. The **open** menu shows remaining gaps inside your working hours. Click the week’s open time to check each day. Selecting a gap starts a task that fits it. A plus button adds an untimed task on the selected day.
- Drag an unscheduled task onto the day or week to block time. Drops snap to the nearest quarter hour. Drag a block to change its start, or drop it back in the tray to remove its time. Dropping on the month calendar assigns a date and preserves any existing time. In compact windows the tray opens from the toolbar.
- Click any block or tray task to enter a precise time and duration, pick **Date only**, or move it back to **Inbox**. **Find opening** suggests a free start within your working hours. The contextual menu also supports editing and completion.
- An overlap or a placement past a deadline asks for review. **Undo** reverses the whole last planner action while its notice is visible. If another window or an agent already changed the task, Daymark retains that edit and asks you to review the current schedule.

## Preview a plan

If you missed a block, a meeting ran late or two tasks overlap, choose [**Replan…**](Reschedule.md). Choose which timed tasks can move and review their new starts before saving.

[Task prerequisites](Dependencies.md) set the order for linked work. Use **Plan** to schedule several related tasks. **Find opening** keeps other tasks in place.

**Plan…** proposes slots for one, three or seven calendar days. Set the start, end and minimum gap between blocks. Choose [Working hours](WorkHours.md) for a different schedule each weekday, protected breaks and exceptions. Include undated Inbox tasks or limit the proposal to items already assigned to these days. When using simple hours for a multi-day plan, you can skip weekends. Untick a suggestion to see what else fits. Nothing moves until you apply the plan.

The planner considers open tasks with no start time. It orders them by earliest deadline, then whether they already have a date, then higher priority, earlier scheduled day and finally age. A later day can win a contested slot when its task has an earlier deadline or higher priority. It chooses the earliest free quarter hour for each task. Tasks with dates remain on those dates. It keeps existing blocks fixed, including completed ones, and avoids past starts. It won’t split long tasks or book past a deadline. If a task cannot fit, the preview gives a reason. This is a deterministic first-fit algorithm, so excluding one long task may make room for several shorter ones. No model or network is needed.

## Reading the calendar

Bar lengths compare each day’s booked minutes with the daily target in Settings. The total counts overlapping minutes once. A warning marks double booking even when the day is under the target. The flag in the month grid marks an open deadline. The week begins on the weekday configured in the system calendar.

Durations use local clock minutes. A block ending exactly at midnight counts toward the prior day. A longer block appears on both days. A deadline includes the full named day. Clock changes can make actual elapsed time differ from the displayed duration. Automatic planning skips nonexistent spring clock minutes and chooses the first occurrence of a repeated time.

## For contributors

`Planner.days` makes a single pass over the task collection. `PlannerDay.clusters` handles minimum display heights independently from actual conflict calculations. `Planner.preview` computes proposed changes, and `Planner.applyReviewed` compares them against a fresh proposal inside the write transaction. Manual changes and undo use `Planner.apply`. Keep the widget, CLI and views on these shared calculations.

Test with an empty calendar, overlapping events, one-minute blocks, a task spanning midnight, late work and a Sunday-first or Monday-first locale. Check keyboard scheduling, date and time assignment, drag and drop, decline and confirm a collision, preview exclusions, undo, and a second writer changing the task before a plan is applied. Compare daily totals against the widget in light and dark appearances.
