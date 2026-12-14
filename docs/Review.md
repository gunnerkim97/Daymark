# Review the day or week

Open **Last 7 days** on the dashboard. Choose the completion count for a week of finished tasks, the timer total for a week of focus sessions, or any bar for that date. Even an empty day can hold a reflection.

For a longer personal entry, choose the book button beside a date to open [Diary](Diary.md). Diary entries stay separate from the reflection and the weekly note.

## Finish the day

1. Choose **Today**. Check the open tasks and any session notes you left yourself. Click a task title to edit it. Its circle changes completion and offers Undo. Click a session to read or edit its note.
2. Choose **Reflect**. Write a highlight and a next step, or fill an empty field from a completed task or session note. Each menu offers up to 20 recent items from the day. You can edit the text before saving.
3. To turn the next step into a new task, select the checkbox before saving. Tomorrow means the day after today, even when writing about last week. Daymark checks for an open task with the same title already planned for tomorrow.
4. Choose **Carry forward** to move work you already planned. Check the tasks to move and choose a destination. The preview totals their estimated durations, counts start times that will clear and flags deadlines the move would miss. You can leave late tasks behind. The move keeps deadlines, steps, project links and reminder settings. A reminder waits for a new start time. Press **Return** to proceed or **Esc** to cancel. **⌘Z** restores the previous schedule while the Undo notice is visible.

Carry forward moves only work planned before the destination. The weekly action uses the open tasks in the visible seven days and honors the project filter. A moved task leaves its original day. Use [Planner](Planner.md) to find a time for it.

## Compare seven days

The range ends today when you first open Review. The arrows move by seven days. Choose a figure in **Prior 7 days** to see the records behind that comparison. Each seven-day period includes both endpoints. Today may still be in progress.

| Measure | What counts |
| --- | --- |
| Completed | Tasks by the local day they were checked off, including work planned for a different date. Reopening a task removes its completion. |
| Focus time | [Work sessions](Focus.md) by the local day they ended, including manual entries. An early finish counts only recorded time. Breaks and active timers contribute nothing. |
| Still open | Unfinished tasks currently planned for those dates. Rescheduling changes the count. An estimate is the full planned duration, even when some work has already been recorded. |

Choose a measure to change the chart and the list underneath. The project bars show each group’s share of that measure. Select a project name for its activity or a number for that exact measure. **All projects** clears the filter. A linked session follows its task’s current project, even after the task moves. Open focus, work without a project and sessions with a removed task stay separate.

Daymark adds the seconds within each day and counts whole minutes. Each project uses the same rule on its own sessions. Two projects with 40 seconds each can therefore show zero minutes apiece while the day shows one minute. A short session still appears in the session list. A timer measures only recorded focus, so Review never subtracts it from a task estimate or treats the difference as time saved.

## Compare estimates and record work

Choose [**Time log**](TimeEstimates.md) to see 7, 30 or 90 days. The comparison pairs each completed task’s current estimate with its linked recordings through the last day. The entries list shows sessions that ended in those dates, including open work. Choose **No time** to find tasks missing a recording, **Log time** to add one, or expand a task to draft your next estimate from its history. Time log requires Tasks and Focus.

## Keep a weekly note

Choose **Week** and **Draft note** to open an editable **Library** draft. It includes the visible totals, daily focus time and up to 12 completed and 12 open task titles per day. A longer list shows how many were omitted. Long titles and reflections are shortened with an ellipsis. The all-projects draft includes daily reflections. A project draft leaves them out. Session notes stay with their timers unless you explicitly copy one into a reflection.

The draft remains local and unsaved until you choose **Save note**. A saved note is an independent snapshot. It can be searched and read through Library and connected tools with note access. No model runs or external sharing happen when you review your work.

## Storage and controls

- Reflections stay in the workspace. Edit a day’s reflection to change or delete it. Deleting a reflection leaves any task or note you created in place. A competing edit stops the save so you can copy your changes and reopen the latest version.
- The [workspace archive and database backup](Portability.md) include reflections. Recovery preserves existing entries for the same day.
- Turning off Tasks hides task entries, project comparisons, carry forward and task creation. Turning off Focus hides its measurements and session notes. With both off, the chart shows days with reflections. Turning off Projects removes project filters. Turning off Library hides the draft action. Disabling Review preserves its records.
- With the [CLI](CLI.md), run `daymarkctl review days --days 14` to inspect two seven-day periods in date order. The read-only MCP command uses the same calculation. The command returns daily counts and focus minutes. It omits reflection text. Desktop module switches are separate from tool permissions.

## Design references

[Sunsama’s weekly review](https://help.sunsama.com/docs/usage-guides/weekly-objectives/weekly-planning/) connects daily accomplishments with time spent in each area. [OmniFocus’s Review perspective](https://support.omnigroup.com/documentation/omnifocus/universal/4.7.1/en/perspectives/) makes room to reconsider one project at a time. Both informed the choice to let people inspect the work behind a number and decide which tasks to carry forward.
