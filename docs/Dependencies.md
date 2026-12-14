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
