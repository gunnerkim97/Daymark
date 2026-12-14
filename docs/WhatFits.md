# What fits?

Press **⇧⌘F** or open **What fits?** from the dashboard, Tasks or Planner. Both Tasks and Planner need to be enabled. Starting from a project selects that project. Starting from Planner uses its selected date if it is still ahead.

From a saved [Return window](ReturnWindows.md), choose **What fits?** beside a free interval to select that opening. Changing the date resets the selection.

1. Choose a day. The teal segments mark free time. Use the time menu to choose another opening. The first suggestion uses the earliest opening that fits any eligible task.
2. Select a maximum duration or **Full gap**. Choose **Shortest first** for a quick task. The same menu lets you include or leave out the Inbox.
3. Review the proposed end time. Click a title to open task details. **Reserve** assigns one task to the start of the opening and leaves the other tasks alone. Press **⌘Z** while the confirmation is visible to undo it.

## How tasks qualify

A task is eligible if it is untimed, planned for this day or in the Inbox, and fits entirely in the selected opening. Its project must be active. Every prerequisite must already be complete. A task that must precede a scheduled delivery has to finish before that delivery. Work with a past deadline needs a new decision in Tasks.

By default the order favors deadlines on that date, work that unlocks other tasks, the day’s existing list, priority and upcoming deadlines. Up to eight choices are shown. **Shortest first** uses duration first. Daymark uses no language model for this calculation.

[Working hours](WorkHours.md), protected breaks, the gap between blocks and [selected calendars](Calendar.md) reduce the space available. Daymark rechecks the actual opening, task, project, clock and work settings when you reserve. A changed opening requires another choice.

## Agent access

Use the [CLI](CLI.md) or MCP to inspect a free opening without touching your schedule. These tools use the Daymark calendar only. They do not receive Apple Calendar data.

```sh
"$DM" plan fit --day tomorrow --maxMinutes 30
"$DM" plan reserve --day tomorrow --maxMinutes 30 --id "$TASK" --digest "$DIGEST"
```

Choose the UUID from a returned suggestion's task and the digest from that same suggestion. Repeat any options from the first command. The slot boundaries and suggested times are minutes from midnight. Pass `--endingAt` with an opening's end minute to inspect a different gap. A stale selection or a second attempt to reserve it is rejected.
