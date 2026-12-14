# Projects

Use **Projects** to compare the next few days across projects. Choose a row to see what is left, inspect milestones and open notes connected to the work. Sidebar shortcuts open the matching list in **Tasks**. They remain available when the Projects timeline is off.

## Read the timeline

Choose **New project** or open an existing project. The arrows move by the visible interval. Click the date range to jump to another day. **Today** brings the current day back into view. Wider windows offer a choice of one or two weeks.

| Mark | What it means |
| --- | --- |
| Colored time | Total estimated time for open tasks planned on that date. Red highlights work left on a past day. |
| Flag | One or more open task deadlines. A deadline can appear even when the work has no planned day. |
| Diamond | A milestone target. An outline means all milestones on that day are complete. |
| Checkmark | At least one task finished on that local day, even if originally planned for another day. |
| Progress bar | Completed tasks divided by all tasks currently in the project. Each repeat occurrence counts separately. Milestones have their own completion control. |

Select any cell to inspect that project and day. Selecting an empty cell lets you plan work there. The project filter applies to the timeline and the list below it. Paging through six project rows at a time leaves the list scoped to all matching projects.

## Put work on the calendar

1. In the project row, choose today or a future date. Open **Plan a task** and choose an unscheduled task. Choose **New task** for a fresh one. If there are no unscheduled tasks, use **Add task**.
2. Check the estimate before and after the change. A warning calls out deadlines and linked milestones earlier than the proposed day.
3. Choose **Schedule** to assign the day. Deadlines and milestone targets stay fixed. Use **Undo** or **⌘Z** while the confirmation is visible. Daymark checks for intervening edits before it writes or undoes the change.

For clock times and changes to an existing plan, open the task from the day or list. **Planner** can show its place among your other time blocks.

## Set a milestone

Choose **Add milestone**, enter a title and target day, then optionally link one task in the same project. Check the proposed date against the task schedule. Press **Return** to save or **Esc** to dismiss the editor.

- **Move** a milestone by opening its row and editing the date. You can also drag a day with one diamond to another day in the same project. A drop opens a preview. If several milestones share a date, open the day and choose one.
- **Finish** a milestone with the circle beside it. Reopen it from **Done**. The task and milestone have independent dates and completion states.
- **Repair a link** after a task moves or disappears. Choose another task or set **Linked task** to **None**. When a task repeats, the link stays with the original occurrence.
- **Remove** a checkpoint from its editor with **Delete**. The linked task remains available.

## Find the next decision

| View | Includes |
| --- | --- |
| **Key dates** | Open milestones and task deadlines in date order, including missed dates. |
| **At risk** | Past targets, deadlines and plans, work planned after its target, unscheduled work attached to a deadline or milestone, and missing task links. A task and its linked milestone may each need attention. |
| **Unscheduled** | Open tasks with no planned day. |
| **Planned** | Open tasks with a planned day, including past plans. |
| **Done** | Finished tasks and milestones ordered by completion time. |

Select a project to see its purpose, open estimates and logged focus. Click an estimate or risk count to open the matching list. Focus totals include ended sessions on tasks currently assigned to this project. The app adds seconds before rounding down to whole minutes. Active sessions and unlinked timers stay out of this total. **Linked notes** opens the original Library records through their task links.

The dashboard shows up to three active projects. Each row uses the earliest open milestone or deadline. When a project has neither, it uses the earliest open plan. Select a project to jump to that date and its overview. The wide widget adds completion rings and remaining estimates.

## Keep control of the records

**Edit project** changes the name, description, color or archive state. Open **Archived**, select the project and clear **Archive** to restore it. Deleting a project removes its description and milestones and leaves its tasks unassigned. Hiding the widget only changes the dashboard. Disabling Projects preserves the records. Tasks, Library and Focus controls follow their own module settings.

Milestones are stored inside project records in the local SQLite workspace. A SQLite backup or portable JSON archive includes them. Restore the projects and their tasks together to preserve links. Imports keep conflicting local records, including their milestones. CSV is for tasks and excludes milestone data. A milestone day stays on the same calendar date when traveling. Completion timestamps describe actual instants.

## Local tools

Use [the CLI guide](CLI.md) to select the executable and database. Run project commands with the UUID from **project list**. The following shell variables stand for a project ID, one of its task IDs and its latest version.

~~~sh
"$DM" project summary --id "$PROJECT"
"$DM" project milestone --id "$PROJECT" --title "Proof approved" --day tomorrow \
  --task "$TASK" --ifVersion "$VERSION"
~~~

Read the updated project version after every write. Use **--milestone** with its UUID to move or rename a checkpoint, **--task none** to unlink, or **--done true** to complete it. The MCP server exposes summaries in read-only mode. Milestone edits require write access. Both paths use the same project calculations as the app.

[Design references and review scenarios](research/projects.md)
