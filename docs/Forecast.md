# Check the next week before agreeing to more work

Open **Forecast**, choose a bar on the dashboard or use **⌘K → Try a new task**. Choose 7 or 14 calendar days, starting today. In a narrow window, switch between **Overview**, **Day**, **Needs review** and **Try a task** above the chart.

![Seven days of booked, projected and open time with a 90-minute trial and a proposed time](images/forecast.png)

*The example uses a sample week with weekdays enabled and a weekend off.*

## Read a day

The number above a bar shows the working time still open after Planner fits as much upcoming work as it can. Bar height uses each day’s working time. A day off has no working hours. Breaks are outside the bar. Pick any bar to inspect the blocks in clock order. The color key separates four kinds of time.

| Part of a day | Meaning |
| --- | --- |
| Elapsed | Working time that has already passed. Earlier blocks can still appear in the day’s list. |
| Booked | Future working minutes occupied by timed tasks, selected Apple Calendar events and the gaps around them. Overlap counts once. |
| Projected | Additional minutes that untimed work and the gaps around it would occupy. Selecting one of these rows opens its original task. |
| Open | The rest of the working day. Several openings may contribute to the total. |

**Planner** takes you to the selected date. **Working hours** lets you choose which days to work and add breaks or exceptions. Without a saved weekly schedule the app uses Planner’s start and end on every day. Change these assumptions before relying on a projection. The forecast checks the [calendars you selected](Calendar.md) when available. If their information is missing, it waits for availability before showing an opening.

## Test a commitment

1. Choose **Try a task**. Set the duration and the last acceptable day. The deadline includes that day.
2. Check the first uninterrupted opening. Each new start rounds up to a quarter hour. Total time left can exceed the longest usable opening. If the first suitable opening would arrive too late, you can select that later date instead.
3. If an amber count appears next to **Can this fit?**, choose it to open **Needs review**. Your trial duration and date remain available under **Try a task**. A missed block, a dependency or work on hold may need a decision. Unplaced tasks cannot reduce a specific time slot. A proposed opening is a possibility under the displayed assumptions, never a guarantee that everything fits.
4. Choose **Draft task**, give it a name and check the schedule and deadline in the editor. Save to reserve the time. Cancel leaves the workspace unchanged. To find an existing task for a gap, use [What fits?](WhatFits.md).

The projection uses [Planner](Planner.md) to try tasks with a day in view or a deadline through the last day. It follows their prerequisites, including undated work, and leaves unrelated inbox items out. Work on hold keeps existing bookings and gets no new suggestions. The model considers saved occurrences of repeating tasks. It does not reserve future occurrences that have yet to be created. Existing blocks stay fixed even when they overlap. This is one first-fit schedule. A different order or [splitting a task](TaskDivision.md) may produce another outcome.

## CLI and MCP

Read-only clients can use `plan forecast`. Set `DM` as in the [command guide](CLI.md). For example, try a 90-minute request before the end of tomorrow.

```sh
"$DM" plan forecast --days 7 --minutes 90 --deadline tomorrow
```

Choose an optional start day with `--day` and a horizon from 1 to 31 days. Supply `--minutes` for a trial. An omitted deadline uses the last day. The command returns daily figures and a paged list of concerns. `--offset` and `--limit` apply to those concerns. The trial includes a clock minute after midnight and local date when a continuous opening exists. It can also return the first later opening inside the forecast.

The CLI uses saved working hours when enabled and otherwise defaults to 09:00–17:00. Pass the app’s gap explicitly with `--gap`. Apple Calendar is excluded from CLI and MCP reports. They always return `includesAppleCalendar` as false. Trying a duration never changes tasks.
