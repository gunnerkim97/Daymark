# Repeating tasks

Daymark keeps one upcoming copy of a repeating task. Finish it to create the next copy. Each completed task keeps its own day, details, checkmarks and completion time. Future dates in the preview are estimates. They reserve no calendar time.

## Build a schedule

1. Open **Task details** and choose **Plan for** to set the first occurrence. Pick a time and a deadline if needed.
2. Open **Repeat**. The presets cover daily, weekdays, weekly, monthly and yearly. Choose **Custom…** to set the interval, selected days, month position or stop condition. A repeating task also has an **Edit schedule…** link.
3. Choose **Planned day** to follow a regular schedule. Choose **Completion** to measure the next interval from the date you finish. If you change a filter three days late, a 30-day interval from completion puts the next change 30 days after you finish.
4. Check the next three dates, times and deadline flags. Choose **Use schedule** and then **Save** or **Add task**. Canceling the task editor discards the entire draft.

| Need | Choose |
| --- | --- |
| Write on Monday and Thursday every other week | Weekly, every 2 weeks, Planned day, select Mon and Thu |
| Water a plant four days after each watering | Daily, every 4 days, Completion |
| Prepare the books before each month closes | Monthly, Planned day, Last weekday |
| Meet on the second Tuesday | Monthly, Planned day, Second, Tuesday |
| Attend six classes including this one | Weekly with **Ends → After** set to 6 |
| Stop at the end of March | **Ends → On date**, then March 31 |

Set the interval from 1 to 365 units. The count can be 1 to 1,000 and includes the open occurrence. An end date is inclusive. Neither option removes the current task.

**Weekly patterns** use Monday through Sunday. The chosen first task stays on its planned day. Daymark takes the next selected day in the same week, then starts the next group after the specified number of weeks. For a Monday and Thursday pattern every two weeks starting Monday, January 4, 2027, the next dates are January 7, January 18 and January 21. Clearing the weekday choices follows the weekday of the planned date. Day groups and month positions are available when counting from the planned day.

**Monthly and yearly patterns** keep the original day number when a shorter month intervenes. January 31 becomes February 28 in 2027, then March 31. February 29 returns in the next applicable leap year. Moving a copy to another day sets a new starting point. You can also choose a specific first, second, third, fourth or last weekday such as the last Friday. The separate first and last weekday options follow the Mac’s weekend setting. They include holidays that fall on a working weekday.

**Timing** uses local calendar days. A missing clock time moves to the first available minute later that day. If no later minute exists, that copy is flexible. Following copies return to the intended clock time. For a repeated clock time, the first instant wins. A deadline moves by the same number of days as the task. Without a planned date, the first repeat interval uses the date you finish. For completion-based estimates, the preview assumes you finish today and finish later copies on schedule.

## Keep a series useful

* Complete a task from any list, or from **Task details**. The new copy keeps the title, notes, tags, project, estimate, clock time, reminder and priority. Checklist steps start unchecked. Task prerequisites, attached notes and agent activity remain with the previous task.
* Use **Previous task** and **Next task** in Task details to follow a live series. Opening a link saves your edits. Change the schedule on the latest open occurrence. **Stop repeating** keeps the current task and its history.
* **Undo** after completing a task rolls back the completion and removes the newly created copy if it is still untouched and unlinked. Reopening a task later leaves its successor in place. Completing it again cannot create a second successor.
* Use **Saved views → New view** and choose **Repeating** as the state to find current open occurrences. [Pin the view](Pins.md) to keep the list on your dashboard.
* For simple repeating text shortcuts such as *every Monday* or *매주 월요일*, see [Quick capture](Capture.md).

### Catch up without logging work you skipped

Open **Edit schedule… → Skip ahead…** on a planned repeat. Choose the next occurrence, the first available date from today onward or the first date on or after a day you select. Check both date cards, the number of skipped dates and any remaining count. Choose **Use new date**, then **Save** the task.

The same open task moves forward with its checklist progress, links, time, reminder and deadline offset. Skipped dates consume a count limit. The completed-work history stays unchanged. The move always advances at least one occurrence and can skip up to 3,660 at a time. If a schedule ends sooner, choose an earlier target or edit the ending first. A schedule measured from completion has no fixed future dates to skip.

## Local tools

The [CLI and MCP](CLI.md) share the same controls. Start with a preview on an existing task.

```sh
daymarkctl task occurrences --id "$TASK_ID" --repeat weekly --repeatEvery 2 \
  --repeatDays mon,thu --repeatCount 6
```

Set `VERSION` to the original task version in that response. To save the reviewed rule, pass the same options to `task update`.

```sh
daymarkctl task update --id "$TASK_ID" --ifVersion "$VERSION" --repeat weekly \
  --repeatEvery 2 --repeatDays mon,thu --repeatCount 6
daymarkctl task occurrences --id "$TASK_ID" --count 10
daymarkctl task occurrences --id "$TASK_ID" --repeat monthly --repeatMonth second --repeatDays tue
daymarkctl task list --status repeating
daymarkctl view preview --state repeating
```

| Field | Meaning |
| --- | --- |
| `repeat` | A fresh `daily`, `weekdays`, `weekly`, `monthly` or `yearly` preset. `never` stops the repeat. Omit this field to keep other custom options while editing one of them. |
| `repeatEvery` | Interval from 1 to 365 units |
| `repeatBasis` | `planned` or `completion` |
| `repeatDays` | For a weekly plan or a named day of the month. Use `mon,tue,wed,thu,fri,sat,sun` or a subset. JSON and MCP use an array of strings. An empty array clears weekly choices. |
| `repeatMonth` | Monthly plan only. Choose `sameDay`, `firstWeekday`, `lastWeekday` or `lastDay`. Use `first`, `second`, `third`, `fourth` or `last` with a single value in `repeatDays`. |
| `repeatUntil` | Inclusive local date, or `none` to clear the date |
| `repeatCount` | Remaining occurrences including this task, or 0 to clear the count |

Supply only one ending at a time. A new date replaces the count and a new count replaces the date. `task add` accepts the same options. `task show` includes up to three future dates in `repeatPreview`. `task occurrences` returns five by default, with an optional `--count` from 1 to 52 and `--completion YYYY-MM-DD` for a hypothetical finish. A completed or previously advanced occurrence has no further forecast of its own. Follow its `nextID` to see the next task.

To try a skip, give `task occurrences` just `id` and `resume`. Use `next`, `today` or a local date. Verify the proposed `before` and `after`, then supply the returned digest.

```sh
daymarkctl task occurrences --id "$TASK_ID" --resume today
daymarkctl task advance --id "$TASK_ID" --resume today --digest "$DIGEST"
```

Previews are available to read-only MCP clients. Applying a change from MCP requires write access. The move checks the reviewed task again before saving.

## Moving your data

A [workspace export or backup](Portability.md) carries repeat settings and links to subsequent tasks. Keep `repeat`, `repeat_options`, `id` and `next_id` together in a task CSV. The optional JSON object in `repeat_options` also records short-month and clock corrections. A plain preset without corrections has an empty cell. Older tasks without this field continue to repeat using their existing preset.

## Design references

[Things’ repeating to-dos](https://culturedcode.com/things/support/articles/2803564/) informed the distinction between a regular schedule and the elapsed time after completion. Daymark’s task previews, skip behavior and single open successor are local design choices. The local-time rules use Foundation’s [calendar matching](https://developer.apple.com/documentation/foundation/calendar/matchingpolicy/nexttime) and [handling of repeated times](https://developer.apple.com/documentation/foundation/calendar/).
