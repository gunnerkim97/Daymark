# Replan a disrupted day

A meeting ran long and you’ll be back at 11:30. Open **Planner → Replan…**, choose the day you missed and turn on **Resume at**. Set it to 11:30. Daymark looks for openings for unfinished blocks that would have started before you got back. It also checks the rest of that day for conflicts.

## Choose what moves

1. Choose **1 day**, **3 days** or **7 days**. The search begins on the day you chose or today, whichever is later. The dates below the controls show the search window. The return time applies only to its first day.
2. Check the original and suggested starts. Uncheck a task to protect its current time. **Clear** lets you start with no moves. **Suggested** returns to the recommended selection. A task already underway starts unchecked. Selecting it moves the full block.
3. Choose **Review** or press Return. Only the listed moves will be applied. Use **Back** to change the selection, or Escape to cancel.
4. Choose **Apply moves** or press **⌘S**. Planner opens the first moved task’s new day. Use **Undo** or **⌘Z** while the notice is visible to restore the original times, including their original overlaps.

If a task, timer, schedule or opening changed during review, Daymark checks the proposal again before saving. A different proposal needs another review. Undo also checks for changes to moved tasks, linked work, timers and reservations at the original times.

## Why a block stays put

| Result | What to check |
| --- | --- |
| Unchanged | A different block moved away from this one, or you left it unchecked. |
| No opening | Read the reason under the task. Try more days, adjust a deadline or review a [prerequisite](Dependencies.md). A task without a safe opening keeps its original time. |
| Locked | Review both visits together in [Return windows](ReturnWindows.md) if a task is part of a pair. Finish the active or paused focus session, restore the archived project, or correct an invalid local clock time in task details. |

The list covers unfinished timed tasks **starting on the selected day**. A task that ran past midnight belongs to the day it began. Missed starts, overlaps, interruptions, protected breaks, off-hours, expired deadlines and ordering problems can all bring a task into the list. Use [Plan…](Planner.md#preview-a-plan) for untimed tasks.

Daymark keeps existing valid times where moving one side of an overlap suffices. It considers prerequisites, deadlines and priority, then looks for a later free quarter hour. Scheduled work, including completed tasks, takes up space. [Working hours](WorkHours.md), breaks, gaps between blocks, local clock changes and [chosen Apple calendars](Calendar.md) all affect the openings. No block is split. If a task cannot move, Daymark reserves its original time again before placing the others.

A move updates the existing task’s day and start time. Its duration, deadline, progress, links and repeat rule stay intact. A new planned date or time can affect future [repeats](Recurrence.md). Moving a task never creates or completes another occurrence.

## CLI and MCP

The [CLI](CLI.md) and MCP use Daymark records only. **Use the app if Apple Calendar availability matters.** A preview is local and read-only. MCP exposes `daymark_replan_preview` by default. `daymark_replan_apply` requires write access.

```sh
"$DM" replan preview --day today --resume 11:30 --days 3 --gap 10
```

Review every page with the same options and the returned `nextOffset` as `--offset`. Each row has a task ID, original time, causes, selection and state. A move has a new day and time. Other rows may include a reason. A digest covers the selection across **all pages**. For a smaller selection, preview again with the desired UUIDs as a comma-separated `--tasks` list or a JSON `tasks` array. An empty array keeps all times. Explicit and suggested selections are limited to 96 tasks at a time.

Use the digest from the reviewed preview and repeat the same scheduling options. A stale digest or a repeated application fails.

```sh
"$DM" replan apply --day today --resume 11:30 --days 3 --gap 10 --digest "$DIGEST"
```

The CLI accepts one to seven calendar days. With no active weekly schedule it defaults to 09:00–17:00 and a zero-minute gap. Supply `--start`, `--end`, `--gap` or `--skipWeekends` as needed. Omit start and end when saved weekly hours are active. Use `--resume 24:00` to keep the entire first day clear of proposed starts. The desktop Undo notice belongs to moves made in the app.

## Design references

[Reclaim’s guide to rescheduling](https://help.reclaim.ai/en/articles/4453312-managing-tasks-and-task-events-on-your-calendar) describes recovering a missed block. [Sunsama’s scheduling guide](https://help.sunsama.com/docs/usage-guides/timeboxing/timeboxing-auto-scheduling/) covers moving conflicting work to free time. Daymark lets you review those cases together before changing the local schedule.
