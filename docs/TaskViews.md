# Saved views in Tasks

Choose To do, In progress or On hold to follow live stages on the [task board](TaskBoard.md).

A saved view answers the same question each time you open it. For example, a view for short errands can update as tasks get scheduled, finished or tagged. A task may appear in several views. Completing it changes that one task everywhere.

## Try a view

Open the **Saved views** menu in Tasks. These starters work immediately, including in an empty workspace.

| Starter | What it shows |
| --- | --- |
| Quick wins | Open tasks estimated at 15 minutes or less |
| Due soon | Open tasks with a deadline today or in the next six days |
| Needs a plan | Open tasks with medium or high priority and no planned day |
| Waiting | Open tasks with at least one unfinished or missing [prerequisite](Dependencies.md) |

Select **Ready** as the state to find open tasks with no outstanding prerequisites, including tasks with no links. This filter checks dependencies only. A task scheduled for later can still be ready.

Choose **Customize** to make your own copy of a starter. Choose **New view** to start from your current filters. A temporary search or tag filter can replace an existing condition in this new draft. Set a name, review the matching tasks and choose **Save and open** with **⌘Return**. The count covers every match. The preview shows the first few tasks in plan order. Choose **Show all matches** to see the full list. Remaining time counts only open work.

## Combine filters

Every active filter must match. Start with one condition and watch the preview while adding others.

| Filter | Meaning |
| --- | --- |
| Open, Done or All | Task completion state. Choose **All** for a mix. |
| Repeating | The current open occurrence of each [repeat schedule](Recurrence.md), including a final occurrence. Reopening an older copy with a successor leaves it out of this view. |
| Today list | Tasks planned for today, plus open tasks due today. Choose **All** to include completed work planned today. |
| Overdue | An open task whose planned day or deadline has passed. A missed time earlier today does not count. |
| Planned day | When you intend to do the work. **No day** finds unscheduled tasks, including ones with deadlines. |
| Deadline | The date the work is due. **No deadline** includes scheduled tasks without a due date. |
| Project | Choose one project, all projects or tasks without a project. A renamed project keeps the same link. |
| Max minutes | An inclusive limit from 1 to 1,440 minutes. Leave it blank to allow any estimate. |
| Priority | The lowest priority to include. Choose **High** for high priority only. |
| Tags | **Any** requires at least one listed tag, **All** requires every tag, and **Exclude** hides tasks with any listed tag. |
| Text | A case-insensitive phrase in the title, notes, tags or checklist steps. |

A date window applies to local calendar days. **Next 7 days** starts today, and **After today** starts tomorrow. **This week** follows the first day of the week on your Mac and includes earlier days this week. **Next week** covers the following calendar week. These windows move as the date changes.

## Keep a short list

Pin frequently used views to the sidebar. Press **⌘K** and search by name to open any view. Right-click a pin and choose **Copy Daymark link** for a [local shortcut](Mac.md). **Manage views** lets you find, rename, unpin, duplicate or remove a view. Use **↑** and **↓** to choose a view, **Return** to open it and **Esc** to close. Press **⌘N** in the manager to start a new view. Click the filter badges on a view to see all of its conditions.

If someone else changes a view during an edit, save a copy with another name or reopen the current version. Archived projects stay available for historical views. If a project was removed, a saved view that references it shows a warning and no matches. Edit the project filter to use it again.

Removing a view leaves all tasks and projects intact. Views live in the local SQLite workspace. A full workspace backup includes them. The portable JSON and CSV exports and selective import flows omit saved views.

## Read and save views with daymarkctl

Use `view list` for IDs, live counts and versions. Use `view tasks` with a view ID for matching tasks. Preview a filter before saving it.

```sh
daymarkctl view preview --maxMinutes 20 --tags errand,shopping --tagMode any
daymarkctl view add --name "Short errands" --maxMinutes 20 --tags errand,shopping --tagMode any
daymarkctl view preview --planned unset --due nextSeven
daymarkctl view add --name "Recurring work" --state repeating
```

Pass the saved version to `view update` with `--ifVersion` for a guarded edit. Use `--maxMinutes 0` to clear the duration limit and `--project any` to remove project filtering. See [the CLI guide](CLI.md) for access modes. The read-only MCP server permits list, tasks and preview. Creating or updating views requires write access.


## Check the feature in a development build

Run `DAYMARK_PAGES=views,viewEdit scripts/preview.sh views 1220 850` for the manager and a draft based on Quick wins. Use `DAYMARK_DARK=1` for dark mode and `DAYMARK_EMPTY=1` for an empty fixture. To exercise the task page, save a view in the example workspace and resize to 610 × 555 with horizontal navigation, then to 735 × 645 with the sidebar. Confirm the view name, filter badges and **Edit** and **Clear view** controls stay visible.

The core tests in `TaskViewTests.swift` cover local day and week boundaries, the Today list and overdue filters, text and tag combinations, project renames and removal, persistence, conflicting saves and starter protection. Follow the [contributor guide](../AGENTS.md) for isolated test workspaces.
