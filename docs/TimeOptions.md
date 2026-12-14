# Find a time for one task

Open a task or press **⌘N**, write a title, then press **⌘Return**. Set the duration and choose **Find a time**. If Quick Capture detects a conflict, **Review in Details** takes the parsed title, project and tags into the editor.

![A week of openings and a 45-minute task fitted into the first morning window](images/time-options.png)

1. Each date shows how many continuous openings fit the task. Choose a date, move by a week or select a new start date. A date with no opening explains the limiting condition.
2. Choose an opening or press **⌥↑** and **⌥↓** to move between openings. Each bar shows the task’s proposed position inside that opening. Moving the slider or clicking the stepper moves the start by as little as one minute.
3. **Use** or **Return** changes the editor draft. If a chosen start fills while you are looking, pick another opening before continuing. Review the date, deadline and reminder. **Save** or **Add task** checks the opening again. If another window booked the time, find a new opening. Setting a time manually returns to the editor’s ordinary conflict warnings.

The search starts on the planned day or today, whichever comes later. A deadline or the end of a repeat schedule can bring the search forward. The task’s own time is released temporarily for this calculation. A current start is preserved when possible. A task with no start uses the first quarter hour that fits or the exact opening minute in a tight space.

[Work hours](WorkHours.md), breaks, dates off, gaps between blocks, existing timed tasks, [linked tasks](Dependencies.md) and [connected calendars](Calendar.md) constrain the openings. The date shown is local. Daymark excludes elapsed minutes, overnight placements and gaps in the clock. It leaves flexible work unscheduled.

| Question | Where to go |
| --- | --- |
| When can I do this task? | **Find a time** in the task editor |
| Which task fits this particular opening? | [What fits?](WhatFits.md) |
| How much space would remain after other commitments? | [Forecast](Forecast.md) |
| How can I move several missed tasks? | [Replan](Reschedule.md) |

## CLI and MCP

```sh
daymarkctl plan options --id "$TASK" --day tomorrow --days 7 --gap 10
daymarkctl plan place --id "$TASK" --day tomorrow --days 7 --gap 10 --digest "$DIGEST"
```

The first command is read-only. Each opening includes its day, earliest start (`from`), exclusive end (`through`), inclusive `latestStart`, suggested start, finish and a digest for that suggestion. Numbers are local minutes from midnight. Use `--offset` and `--limit` on the read to page through openings. The day counts cover the full range.

To book, repeat the search parameters and pass the digest from exactly one opening. The write verifies the task, saved hours and current occupancy in a transaction. Changes to other unrelated tasks can leave that choice valid. The MCP functions are `daymark_plan_options` and `daymark_plan_place`. The second requires write access.

The app can include Apple Calendar. The CLI and MCP operate only on Daymark records. They use the saved weekly profile when enabled and otherwise default to 09:00–17:00. Set `--gap` explicitly to match the app.
