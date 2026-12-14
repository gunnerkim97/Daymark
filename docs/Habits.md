# Habits

Choose **Habits → New habit**. Pick a daily goal, the weekdays it applies to, a color and a symbol. The first date is today. For a repeating assignment that should appear in Planner, use a [recurring task](Recurrence.md).

![A piano practice goal with 13 weeks of history](images/habits.png)

## Choose a measure

| Goal | What counts |
| --- | --- |
| Read twenty pages | Choose **Check in**, enter 20 and type “pages”. Use the plus button on the dashboard, or **Set amount** on the page to enter today's total. For a goal of one, click **Check in** once. |
| Send a proof each weekday | Choose **Tasks completed**, enter 1 and enter the tag “print”. Completions count on their local finish date. Leave the tag blank to include all tasks. Reopening a task or changing its tags updates the count. |
| Write for an hour | Choose **Focus minutes** and enter 60. Time includes recorded work and finished timers. Sessions count on their local finish date. Seconds are combined before rounding down to whole minutes. Breaks and running timers are excluded. |

**See records** shows the exact tasks or sessions contributing to an automatic goal. Turning off the source module hides its progress and removes the goal from the dashboard total. Enabling it restores the calculation.

The dashboard shows up to three goals due today, with unfinished ones first. Click a name to inspect that habit or **View all** to see the whole list. Press **⌘K** to find a habit by name.

## Read and correct your history

Choose a square to see its date, goal and amount. A checkmark means you reached that day's target. A dot marks a rest day or pause. A dash marks a skipped day. **Today** returns to the current date.

- Change a manual amount on any scheduled day in the chart. Set it to zero to clear it. Use **Skip day** for an empty day you want to excuse. Choose **Restore day** to count it again.
- The chart covers 91 local dates including today. Its streaks count consecutive scheduled successes within that window. Skipped days, rest days and pauses are neutral. Today's incomplete goal can still be met. A missed or partial day in the past ends a streak.
- **Edit** changes today's target and future dates. Earlier targets stay intact. The original measure, tag and unit remain fixed to keep the history meaningful. Start another habit to use a different measure.
- Choose **Pause from today** in the actions menu to take a break. Resume in the Paused list. Deleting a habit removes its entries and goal history. Linked tasks and work sessions stay intact. Undo is available briefly after a change. Daymark checks for intervening edits before restoring the prior state.

## Transfer or automate

[Workspace JSON and recovery](Portability.md) include the habit, dated goals, skips and manual amounts. To reproduce automatic amounts, also bring the relevant tasks and completed Focus sessions. A full SQLite backup includes all of them.

The [CLI and MCP server](CLI.md) expose the same calculations. The desktop module switch controls visibility in the app. It does not change local database permissions. Read commands return counts and states without source titles or identifiers.

```sh
"$DM" habit list --days 91 --paused true
"$DM" habit history --id "$ID" --days 91
"$DM" habit add --title "Read" --target 20 --unit pages --weekdays mon,tue,wed,thu,fri
"$DM" habit log --id "$ID" --ifVersion "$VERSION" --amount 12
"$DM" habit update --id "$ID" --ifVersion "$NEW_VERSION" --paused true
```

Use the ID and latest version returned by a read or write. Log an absolute total, with an optional `--day YYYY-MM-DD`. Use `--skipped true` instead of an amount to excuse a date. History defaults to 28 days and supports 1 through 366. The read-only MCP configuration omits all three writes.
