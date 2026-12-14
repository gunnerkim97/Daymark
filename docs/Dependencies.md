# Put tasks in order

Open the task that needs to wait. Scroll to **Prerequisites → Link a task**. Search by title or tag and select the work you need first. Repeat for any other prerequisites. Review the links, then save. In the other task, **Unlocks** shows the open work that depends on it. Opening one of those rows saves your edits.

Suppose a printer needs final artwork and an approved budget. Link both tasks to **Send to printer**. They can happen in either order. Once both are done, **Send to printer** changes from *Waiting* to *Ready*. Reopening either prerequisite puts it back in *Waiting*.

- Open **Tasks → Saved views → Waiting** to check unfinished or missing prerequisites. Save a copy to pin it or narrow it to a project. Use **Ready** to find tasks with nothing left to wait for.
- Remove a link with the **×** on its row. Removing a link leaves both tasks intact.
- Links apply to one occurrence. The next repeat starts with no prerequisites.
- If someone deletes a prerequisite, its link stays visible as *Missing task*. Remove it, replace it or recover the original. Unrelated edits still work.
- You can mark real work complete even when a link is outstanding. Daymark never completes a prerequisite for you.

## Find time for linked work

[Planner](Planner.md) proposes time for prerequisites before the tasks that depend on them, keeping existing time blocks in place. It checks scheduled finish times, including work that ends tomorrow. When you already have a delivery slot, the upstream task has to fit before it. An unfinished block in the past needs attention. Mark it done or give it a new time.

**Find opening** moves a single task. To schedule several linked tasks together use **Plan** and include the inbox if necessary. Review the reasons beside any unscheduled tasks. A manual move can override a warning. An automatic plan rechecks the order and available time when you apply it.

## CLI and MCP

Use task IDs, even if two titles are similar. To set dependencies, supply a JSON list of UUID strings for `prerequisites` with `task add` or `task update`. The list replaces previous links. Omit the field to keep them, or send an empty list to remove them. Use the task's `ifVersion` for a checked update.

```sh
"$DM" task list --status ready
"$DM" task list --status waiting
"$DM" task show --id "$DELIVERY"
"$DM" task update --json - <<JSON
{"id":"$DELIVERY","ifVersion":"$VERSION","prerequisites":["$ARTWORK","$BUDGET"]}
JSON
```

`task show` reports the unfinished or missing IDs in `waitingOn`, missing IDs in `missingPrerequisites`, open downstream tasks in `unlocks` and the current `blocked` flag. A task can have up to 64 direct prerequisites. Repeated IDs, self-links, new missing references and cycles are rejected.

[Portable workspace JSON](Portability.md) preserves links and checks for cycles, including links across recovered records and existing tasks. CSV is a flat list for spreadsheets. Use JSON or a full database backup to move links.

## Read the dependency map

Open **Dependency map** from a task’s menu, a linked project or ⌘K. **Choose task** searches titles and tags. Include completed or unlinked tasks when you need to revisit previous work. Use the pin to follow this task from your [dashboard](Pins.md).

* **Direct links** shows prerequisites on the left and dependent tasks on the right. A narrow window stacks those groups above and below the task. Choose a task to center it. ⌘[ returns to the previous one. A purple link marks the incoming step from the longest chain.
* **All stages** follows unfinished prerequisites all the way back, including linked work in other projects. Within a stage, recorded dependencies do not require a particular order. **Ready only** hides waiting tasks. A completed prerequisite satisfies that branch without reopening its earlier work.
* **Longest chain** traces a single route with the largest sum of estimated minutes through to the selected task. **Open effort** adds all the unfinished work once, including shared prerequisites. Estimates omit calendar gaps, breaks, other commitments and resource limits. Missing links make these times partial.

From the [CLI](CLI.md) or MCP, call `path show --id TASK_ID`. Choose `--view chain` or `--view ready` to narrow the result. Pages include the total estimated minutes, ready count and number of missing links. See the [design references](research/task-map.md).
