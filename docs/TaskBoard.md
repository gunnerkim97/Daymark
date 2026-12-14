# Task board

Open **Tasks** and choose Board or the board icon, or search for **Task board** with ⌘K. Select a project or a [saved view](TaskViews.md) to focus on a subset of work. The board uses project, view, tag and text filters. It shows all stages in that set. It leaves the list's day tabs behind when you switch views.

## Two ways to group work

| Group | What moving a card does |
| --- | --- |
| **Progress → To do** | Returns it to the open queue. |
| **Progress → In progress** | Marks work as started, with no timer or schedule change. |
| **Progress → On hold** | Leaves its dates intact. New automatic plans, What fits?, Focus suggestions and Briefing suggestions skip it. Existing blocks still occupy time. |
| **Schedule → Inbox** | Clears its planned day and start time, keeping the deadline. |
| **Schedule → Planned** | Gives an unscheduled task today’s date. An existing scheduled time stays in place. |
| **Done** | Completes the task and creates the next repeat when applicable. Each new occurrence starts in To do. |

Daily alerts and deadlines still surface work on hold. Moving a task between stages leaves the [prerequisites](Dependencies.md) intact. The Waiting label shows an unfinished dependency. You can explicitly reserve time for a held task or move it in Planner.

Drag a card to a column or use its action menu. Choose the plus button in an open column to start a draft with that stage or date. To change a group of open tasks, choose **Select** in the list, select the rows, then **Edit → Progress**. You can also change progress when editing a task.

Reopening through the completion circle restores the previous stage. Dropping a completed task on a progress column reopens it in the chosen stage. Undo checks the affected tasks before restoring previous values. Completing a repeat and reopening it does not create an extra copy.

## Follow work across days

A column footer totals estimated work time. Cards follow the chosen sort order, with latest completions first under Done. Hide Done to make room for open work. In narrow windows, the named controls above the columns jump to offscreen work. The board with no saved view spans days, so missed work stays visible.

Create a saved view with **In progress** as its state. Pin that view on Dashboard for a short list of work to resume. A filtered board immediately hides items that stop matching after a move. See the [design notes](research/boards.md).

## CLI and MCP

Use [daymarkctl](CLI.md) with the task or view commands. The stage on an open task is todo, doing or hold. Completing the task reports done, and reopening restores its last stage.

~~~sh
"$DM" task add --title "Check paper samples" --stage doing
"$DM" task list --status doing
"$DM" task update --id "$TASK" --stage hold --ifVersion "$VERSION"
"$DM" view preview --state hold
~~~

Use task complete and task reopen to change completion. The MCP server permits reads by default and requires write access for edits. JSON and SQLite preserve progress. Existing tasks without an explicit stage start in To do.
