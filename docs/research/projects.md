# How people track a project across days

## The planning question

A day plan can show an empty Thursday even while the print proof is due Friday and its review has no date. Projects gives those three facts a shared home. Each project gets a row. A checkpoint, a task deadline and a plan for doing the work have distinct marks. The person can inspect a date or open the original task.

## Design evidence

| What other tools support | Daymark decision |
| --- | --- |
| [Linear’s project timeline](https://linear.app/docs/timeline) separates a broad project view from issue detail and supports changing the time scale. | At desktop widths, switch between seven and fourteen days. Keep the date header and project progress aligned. Show exact task names on demand. |
| [Linear’s milestones](https://linear.app/docs/project-milestones) organize work around checkpoints with target dates that can move. [Asana’s timeline](https://help.asana.com/s/article/plan-and-execute-projects-with-timeline?language=en_US) uses diamonds for milestones and keeps changes to tasks in sync between views. | Keep one shared source for planned work. A diamond opens a project checkpoint. A drop opens the same review sheet as keyboard editing. Its preview shows the proposed date and the linked task’s existing schedule. |
| [Linear’s project overview](https://linear.app/docs/projects) brings purpose, links and work together. | A project opens its description, outstanding minutes, recorded focus, upcoming dates and the notes attached to its tasks. Ongoing work can remain open without an arbitrary finish date. |
| [Reminders on Mac](https://support.apple.com/guide/reminders/view-reminders-in-lists-or-columns-remn1d887139/mac) offers distinct presentations of the same items, including a place for reminders outside named sections. | Unscheduled work has a separate list. A deadline still appears if the task has no planned day. Tasks without a project stay in Tasks. |
| [Linear’s project graph](https://linear.app/docs/project-graph) draws on delivery history when estimating completion. | Personal project histories can be short. Show estimates already entered on tasks, actual completions and observed date conflicts. Leave quiet days blank and avoid guessing a delivery date. |

These are design references and product decisions. They do not measure whether Daymark improves productivity.

## Checks worth repeating

- Give a task a deadline and leave its planned day blank. Find it from both **Unscheduled** and **At risk**. Choose a day after its deadline, then move the plan earlier. Check the warning from the project and the tools.
- Link that task to a milestone. Drag the milestone earlier, inspect the preview and cancel. Repeat with keyboard editing and save. Verify the linked task kept its original deadline, day and time.
- Complete work on a different day from the plan. Inspect its checkmark on the day of completion. Compare the widget and timeline counts with Tasks.
- Archive every project, disable Tasks and restore a project from **Archived**. Confirm that the milestones and dates survive.

## Native review on 14 December 2026

I used the native renderer with disposable databases. The fixture sets contained zero, one, four and twenty-five active projects, plus an archived-only case. One project had a long Korean title. Schedule data included missed days, tasks planned after their checkpoints and overlapping flags and diamonds.

| Reproduction | Finding and change |
| --- | --- |
| Open twenty-five projects with the sidebar at 735 × 650. Scroll to the risk list. | The native segmented control pushed the card past the right margin. Compact windows now use a menu. A second render showed both card edges aligned with the toolbar. |
| At 620 × 620, open **At risk** for a Korean project name and an English task title. | The linked task crowded out the warning. Compact rows now give priority to the warning and keep a separate link control. |
| Compare horizontal windows at 883 × 850 and 884 × 850. | The first shows seven days and the second offers fourteen. Changing scale keeps durations, flags and diamonds aligned with the day headers. |
| Open one project at 610 × 555, four in a dark horizontal window at 1110 × 770 and the standard sample at 1220 × 832. | The original detail toolbar duplicated the shell’s New Task control. The shell now supplies capture, and the selected day still offers a date-specific task action. |
| Disable Tasks, Focus and Library with a project selected. Archive all projects and return to the overview. | The project view omits the module shortcuts. The empty state retains the Archived menu for restoring a project. |

A separate offscreen AppKit test used clicks on the widget at 235, 740 and 960 points, selected a project row and returned to the overview. It completed a milestone without completing the linked task. It also scheduled an unscheduled task with Return, undid the change with Command-Z and checked the milestone review with Escape and Return. A new database connection saw the revised milestone date and unchanged task. Dragging and VoiceOver remain manual checks.
