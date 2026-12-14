# Plan a day with Briefing

Choose **Briefing** in the sidebar, the navigation bar or on Dashboard. By default, it follows the current day. Use the arrows or choose a date to look ahead. **Today** returns to the live date.

## Decide what matters

1. Choose **Edit**. Add a short intention and up to three open tasks. Search by task title, project or tag. At the top of the list Daymark suggests ready tasks with close deadlines, work already planned for this day and unscheduled work.
2. Use the arrows to order your priorities. **Save briefing** or **⌘S** keeps your choices. A task’s day, start, deadline, urgency and reminders stay unchanged. From Tasks, the **Daily priorities** menu can add a task to today or tomorrow. When all three slots are full, choose the one to replace.
3. Use a task’s circle to complete it, its title to edit it or its timer to open Focus. These are the original tasks, so checking one off here updates Tasks, Planner and Dashboard too. An unavailable task can be removed in Edit.
4. Compare your priorities with **Time planned**. The colored bar divides the estimates of open tasks scheduled for the selected date into priorities and everything else. Priorities in the inbox or on a different day have no share of that bar. The separate availability figure uses Planner’s working hours, breaks, occupied time and gap settings. Flexible tasks still need a slot. Choose **What fits?** to preview one.

## Clear an item from the briefing

**Needs attention** includes tasks due by this day, overlapping blocks, work waiting on prerequisites, open milestones and [decision reviews](Decisions.md) due by this day. Each task appears once, with deadlines first. Today also includes agents waiting for you, failed agent runs since yesterday and enabled routines needing attention. Selecting an item opens the relevant task, project, decision, run or routine.

A checkmark moves an item to **Reviewed** for this date. It never completes a task, changes a deadline, dismisses an agent request or retries a job. Restore an item from Reviewed or use Undo. Resolved items leave both lists. A changed deadline or new agent update can bring a previously reviewed item back.

These views always use the current state of the work. Selecting a previous date shows its saved intention and links, with the linked tasks as they are now. The page respects the module switches. Disabling Briefing hides the page, widget and task actions. It preserves the daily records.

## Prepare an update

Use **Share…** to see exactly what would leave the page. Intention and priorities start selected when available. The schedule and alerts are optional and include at most the first ten entries each. **Copy** puts the preview on the Mac clipboard. **Draft for agent…** opens the same text in a new Planner request with no attachments. Edit the text, select a connection and preview the request before running it. No message is sent by opening the draft.

## Use the tools

```sh
"$DM" brief show --day today
"$DM" brief set --day today --ifVersion "$VERSION" --intention "Send a proof to the editor"
```

Use the version returned for that day. In JSON input, the optional `tasks` array takes up to three distinct open task UUIDs in the desired order. Supply an empty array to clear them. Omit a field to leave it alone. Version checks catch intervening edits, including a concurrent save in the app. The command never schedules or completes a task.

`brief show` is available to read-only MCP clients. `brief set` requires write access. Like the other tools, they read workspace records independently of the Mac’s module visibility settings. Apple Calendar data is only available in the app. The saved briefing includes the intention, task IDs and opaque identifiers for reviewed items. A full SQLite backup includes the daily records.
