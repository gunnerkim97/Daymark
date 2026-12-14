# Compare estimates and keep a time log

Open **Review → Time log** or choose **Time log** in [Focus](Focus.md). From the dashboard, choose the focus total in **Last 7 days**, then **Time log**. Start with **7 days**, **30 days** or **90 days**. The arrows move one period at a time. **Today** brings the end of the range back to today.

## Read the two totals

Suppose you estimated 45 minutes for a proof. You worked 20 minutes on Sunday and 35 on Monday, then checked off the task on Monday. For a period beginning Monday, the comparison shows 45 minutes estimated, 55 recorded and a difference of +10 minutes. The period log includes Monday’s 35 minutes. Sunday’s session still appears when you expand the task.

| View | What it includes |
| --- | --- |
| **Compared** | Tasks checked off in the period with some recorded work. Each estimate is the task’s current duration, including a default if you kept it. Recorded time includes all linked sessions that ended through the last day, even if they started earlier or you logged follow-up work after completion. |
| **No time** | Completed tasks without recorded work through the last day. Zero-second sessions also land here. These estimates stay out of the comparison. |
| **By project** | Paired estimates and recordings for each current project. Choose a project for its tasks, or its **In period** total for the sessions behind that figure. Open focus, removed tasks and tasks without a project stay separate. |
| **Entries** | All finished work sessions ending in the period, including open tasks. **Logged in period** splits this total between timers and manual entries. |

A negative difference means less time was recorded than estimated. Some work may be missing. No time is credited as a saving, deducted from scheduled blocks or used to change a task automatically. Reopening a task removes its comparison. Moving a task between projects moves its linked sessions with it.

Times use the Mac’s current time zone. A session that crosses midnight belongs to the day it ends. Changing zones can change its day. The log adds recorded seconds and keeps partial minutes. The [weekly review](Review.md) adds whole minutes per day. Breaks and active timers contribute nothing. A timer’s timestamps can span pauses, while its recorded duration leaves those pauses out.

## Use a measurement next time

Expand a task to inspect each session. Choose **Draft … task** to start a new task with the recorded duration rounded up to whole minutes. The draft keeps an available active project. Enter a title, adjust the estimate and save when ready. Multi-day totals longer than 24 hours are too long for one task. Break that work into smaller pieces.

## Add or correct work

1. Choose **Log time**. Pick a task, including a completed one. Search by title, tag or project. Use the arrow keys and **Return** to choose.
2. Set the end date and time. Enter 1 to 480 whole minutes for one continuous block. Review the calculated start and end before pressing **Return**. **Esc** cancels.
3. Choose a manual entry to correct its end or duration. Corrections preserve the original task link and note. Use the entry menu to edit a note, open the task or delete a session. While the notice is visible, **⌘Z** can undo the change if the entry is still unchanged.

A manual entry must have an existing task and an end time in the past. Split work around breaks. Daymark rejects an overlap with a recorded work session, including a running or paused timer. The timer stores the amount of time you worked without the exact intervals of each pause, so the whole span stays reserved for this check. Finished breaks leave no history to check. Editing a manual entry leaves the live clock alone. Measured timer durations cannot be rewritten.

## Storage and controls

Manual entries are finished focus sessions. They appear in Focus, Review and linked project totals. They travel with focus history in [JSON exports and database backups](Portability.md). Task CSV and schedule exports carry planned durations. Deleting a task leaves its session history, including its saved titles and notes, in the workspace. Delete the sessions separately to remove them. Restoring an archive preserves existing local records. If imported or older sessions overlap, the report sums their recorded durations independently.

Time log requires Review, Tasks and Focus. Turning off Projects hides its grouping and filters. Hiding a module preserves records and leaves [tool permissions](CLI.md) unchanged.

## CLI and MCP

Use the executable and isolated workspace described in the [command guide](CLI.md). Replace example identifiers and timestamps with the values you intend to use.

```sh
"$DM" review estimates --days 30
"$DM" review estimates --days 7 --view missing
"$DM" review estimates --days 90 --view projects
"$DM" review estimates --view entries --project PROJECT_ID --limit 20
"$DM" focus log --task TASK_ID --endedAt 2026-10-05T12:25:00+09:00 --minutes 20
"$DM" focus correct --id SESSION_ID --ifVersion VERSION --endedAt 2026-10-05T12:25:00+09:00 --minutes 25
```

- **review estimates** is read-only. Supply a local **day** through today and **days** from 1 to 366. Views are **compared**, **missing**, **projects** and **entries**. Choose a project UUID, **unassigned**, **openFocus** or **missingTask**. Use **offset** and **limit** for paging. Totals cover the whole selection. Task results carry the current estimate in minutes and recorded time in seconds. The report omits session notes.
- **focus log** and **focus correct** require MCP write access. Supply an ISO 8601 timestamp with whole seconds and an explicit zone. An offset disambiguates a clock hour repeated at the end of daylight saving time. Get the current entry version from **review estimates --view entries** or **focus history**. Stale corrections fail. Session history and correction results can include session notes.
- No calendar, agent or external service is involved. The [design notes](research/time-estimates.md) explain the separate totals.
