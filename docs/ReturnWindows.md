# Return windows

A render takes 75 minutes after setup and you want to check it within half an hour of finishing. Can you attend a meeting in between? Open **Return windows** in **Projects & people**, or select the clock with a circular arrow in [Planner](Planner.md) to start from the displayed date. Enable Tasks and Planner in Settings.

## Try a render

1. In an empty workspace choose **Try this example**. It fills two editable titles and timing rules. You can use **New pair** for your own job. Nothing is booked yet.
2. Choose a date and earliest start. The example uses 15 minutes to start the render and 15 minutes to check it. For each visit, enter a new task or choose **Use task…** to find an existing one. An Inbox task can take a date. A dated task keeps its day. A timed task keeps its exact start, including a time between quarter hours.
3. Set **Unattended time after setup** to 75 minutes and **Start the return within** to 30. **Find times** checks both visits. Try adding a Planner meeting from 10:30 to 11:15 first, with regular working hours from 09:00 to 17:00 and a zero-minute gap.

| Setup | Ready | Latest start | First return | Result |
| ---: | ---: | ---: | ---: | --- |
| 09:00–09:15 | 10:30 | 11:00 | — | The meeting covers every valid start. |
| 09:15–09:30 | 10:45 | 11:15 | 11:15–11:30 | Fits exactly at the limit. |
| 09:30–09:45 | 11:00 | 11:30 | 11:15–11:30 | Either 11:15 or 11:30 works. |

4. Select a row to inspect its two solid blocks. The dashed span between them stays available for other bookings. The line with dots shows the acceptable **start** times. The triangle points to the chosen start. **Return at** appears when several choices fit. The comparison table always shows the earliest fitting return for each setup.
5. To allow for timing error, choose **Allow ±15m**. The 09:30 setup keeps the same 11:15 check but can accommodate a finish anywhere from 10:45 through 11:15. Daymark compares both kinds of error, chooses the pair with the largest allowance in both directions and keeps the earliest setup in a tie. A finish before the end of setup never counts. **Use first fit** returns to 09:15.
6. Choose **Review visits…**, check both titles, dates, times and whether each task will be created, scheduled or kept in place. **Reserve visits** saves both or neither. Return advances through the steps and Escape goes back or cancels the review.

![Choosing a 09:30 setup and 11:15 return after comparing the 09:00 miss and the 09:15 first fit](images/return-flexibility.png)

The pair accounts for **30 working minutes**. With that meeting and the 09:15 setup, **Free before return** shows 09:30–10:30. Choose [**What fits?**](WhatFits.md) beside the opening to find an eligible task for that specific hour. A new meeting, off-hours, a protected break or a minimum gap can shorten this list. Nothing launches a render, monitors a process or marks either task complete.

## When the estimate changes

After setup, use **Ready now** when you observe the result. It records that instant without moving either visit. **Clear mark** returns to the estimate. If the render finishes at 10:30, 15 minutes early, the new latest start is 11:00. Your 11:15 booking is now 15 minutes late.

- **Check return times** keeps the first visit and timing rules in place. If the meeting is over early, update the meeting first. Review any new opening before applying it.
- A late finish can leave the original visit too early. The search starts at the observed instant, then checks for the next valid opening. For a first visit already underway, the earliest late option is available only when no on-time option exists. Review shows the number of minutes beyond the latest start and requires you to accept that delay separately. The limit stays visible.
- For an upcoming pair, **Replan visits** can change the date, rule or times. Existing timed tasks stay fixed. Manually moving a task in Planner makes that time its new fixed booking during review. After an independent change or deletion, **Check visits** keeps the previous reservation visible alongside the actual task details. Reload changed tasks before searching again.
- Task completion is independent of readiness. Complete each task as usual. A finished return does not prove when it began.

## How the search works

Flexible starts use quarter hours. Each visit must fit inside one continuous opening. The search respects [working hours and breaks](WorkHours.md), gaps between blocks, [prerequisites](Dependencies.md), inclusive due dates, existing tasks and selected [Apple calendars](Calendar.md). Calendar access is optional. Without selected calendars, the check covers Daymark alone. With selected calendars, wait for their availability to load. Busy intervals stay in memory. Return windows does not request access, add calendar events, contact a model or schedule its own notifications. Existing task reminder settings still apply.

Choose separate open tasks. Tasks on hold, in archived projects, repeating or split tasks, [Dispatch](Dispatch.md) bookings and tasks in an active or paused Focus session cannot be used. A task cannot belong to two return windows. A return can depend directly on setup. Mark the first task complete before replanning such a return after setup ends.

The unattended interval runs from the **end** of setup. Allowed waiting time is 1–1,440 elapsed minutes and the return tolerance is 0–1,440 elapsed minutes. Both ends of the start window count. **Allow the return on the following day** adds just that date to the search. A visit may end exactly at midnight. A suffix such as +1 identifies the next date. Planner skips nonexistent local starts and uses the first occurrence of a repeated clock minute. Visits must retain their stated duration across a clock change. An unattended wait can cross that change. After a change of time zone, inspect the original instants and local task times, then remove the link and make a new pair if needed.

[Replan](Reschedule.md) and [Days together](DaysTogether.md) keep linked visits fixed. Bulk changes and quick moves can ask you to review the visit in Planner. Planner shows a warning before you move one manually. If you remove a time, automatic planning and What fits? skip that linked task until you review the pair or remove the link. The ordinary task editor and authorized task tools can still edit individual tasks. Review checks current tasks, working hours and availability again. Save checks versions inside a local database transaction. An intervening edit can require a fresh review even when the displayed titles have not changed. External calendars can change after the most recent refresh.

## Use the dashboard

Try the **Between visits** layout, or add **Return windows** to an existing layout. [Five sizes](WidgetSizes.md) support **Next return** and **Saved windows**. Glance opens the next pair or the full list. Standard and Wide show the booked and latest starts, with a separate action to open the return task. Saved windows lists up to three pairs and opens the selected one. Tall and Large combine both views. When no windows exist, start a blank pair or try the example. The page search matches either task title.

![Glance, Standard and Wide Return windows widgets with sample bilingual titles in dark mode](images/return-widgets.png)

## Control the records

- **Manage → Release visits…** is available before the first visit. It returns originally dated tasks to date-only status. Newly created and original Inbox tasks go to the Inbox. Existing fixed bookings keep their times. Changed tasks, a new dependent booking or active Focus can prevent release.
- **Manage → Remove link…** removes the pair, readiness mark and sharing choice. It keeps both tasks and any edits. If one task was deleted elsewhere this action leaves the surviving task alone.
- **Undo** is available while the notice is visible. It checks for later edits, links, schedule changes and elapsed start times. Undoing the initial booking can delete untouched tasks created during that booking. Releasing a pair later always keeps the tasks.
- Disable Return windows in Settings to hide its entry points and keep the records. Hiding only the widget preserves the page. Disabling Tasks or Planner makes paired content unavailable until those modules are enabled again.
- A [full backup](Backups.md) includes the links, marks and sharing choices. Portable task exports and recovery preserve the ordinary tasks separately. Restoring those tasks alone does not recreate the pair.

### CLI and MCP

Each pair starts private. **Include this pair in tool counts** allows `daymarkctl returns status` and the read-only MCP tool `daymark_returns_status` to count that pair. Clear the check to revoke access immediately. The only fields are `windows`, `readyMarks` and `overnight`. Overnight compares the start dates of the two visits in the recorded time zone. No identifiers, names or times are returned. A workspace with no shared pairs returns three zeros. Disabling Return windows, Tasks or Planner blocks this command. Ordinary task permissions apply independently to the two tasks.

## Reproduce the checks

Use temporary databases and the hidden preview renderer. From the repository root run

```sh
scripts/check-core.sh
swift build --product daymarkctl -j 2
python3 -B Tests/CLI/ReturnWindows.py .build/debug/daymarkctl
JOBS=2 scripts/check-return-windows.sh
JOBS=2 scripts/benchmark-return-windows.sh
SKIP_BUILD=1 DAYMARK_PAGES=returnWindows,returnDetail,returnChoices,returnApproval,returnCards scripts/preview.sh returns 1220 832
SKIP_BUILD=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal DAYMARK_DARK=1 DAYMARK_PAGES=returnWindows,returnDetail,returnExample,returnLarge scripts/preview.sh returns-dark 610 555
SKIP_BUILD=1 DAYMARK_EMPTY=1 DAYMARK_PAGES=returnWindows,returnCards scripts/preview.sh returns-empty 610 555
```

The focused core tests cover the meeting example, an independent minute-by-minute search, early and late observations, time zones, both New York clock changes, midnight, conflicts, task protection, concurrent writes, grouped Undo and backup recovery. The command fixture verifies consent, revocation and both supported MCP revisions. Hidden native checks use synthetic records and a second database connection. They exercise the editable example, an existing 45-minute task, both widget views, every widget size, a real reservation inside the gap, stale review, Undo and a finish 15 minutes early. Screenshots go under `.audit/`.


The timing study uses a temporary debug workspace, a fixed meeting and up to 10,000 unrelated historical tasks. It records the median of five runs after one warm-up. Search and review run in the background in the app. Confirmation in the same minute can reuse the checked pair on the same database connection while still verifying permissions, available calendar data, row versions and exact start instants. A later minute or a different connection requires another search before confirmation. Compare the two confirmation columns to see that cost.
