# Triage and task templates

Both tools live in Tasks and the File menu. They work in the local workspace without a network connection or a model account.

## Review the inbox

Press **⇧⌘I** to review open tasks with no planned day and tasks with a missed day or deadline. The current project limits the review. Search text, tags and the visible task tab do not. Each task appears once, overdue tasks first. Daymark takes the list when you open the review, so a new task or repeat will wait until next time.

| Key | Action |
| --- | --- |
| **1** or **2** | Plan for today or tomorrow. |
| **3** | Pick a later date from the calendar or type it into the date field. Press Return to schedule. |
| **D** | Toggle whether a deadline moves when the chosen day falls after it. |
| **P** | Choose a project. Press **0** for no project, **1–9** for a listed project, or use the arrow keys and Return. |
| **F** | After changing the project, file the task without changing its day. |
| **⌘Return** | Mark complete and continue any repeat schedule. |
| **S** | Skip without changing the task or its project. |
| **⌘Z** | Undo the last decision or revisit a skipped task. Repeat to go back further. |
| **⌘R** | When a task has changed elsewhere, refresh that card. |
| **Esc** | Back out of the date or project picker, or close the review. |

The project selection takes effect when you file, schedule or complete the task. Filing an unscheduled task leaves it in the inbox. Scheduling releases any previous clock time. An existing reminder waits until you set another time. Deadlines stay fixed by default, so a missed deadline can keep a task overdue after rescheduling.

Daymark saves each decision immediately. Undo is available until you close the review. If a different window or tool edits the task, Daymark protects the newer version. When a repeat has created another task, undo also checks that the new task has no edits or new links before removing it. Choose **Keep edits** to leave a conflicting change in place and return to earlier decisions.

## Make a reusable plan

1. Open **Task Templates** with **⇧⌘T**. Choose **New** (**N**) for a blank plan or **Capture** (**C**) for a task or project. Capture includes open tasks unless you turn on **Include completed**. You can also select tasks in the task list and use **Save template**.
2. Name the template and select each task card to edit it. **⌘=** adds a task. Enter one checklist step per line and separate tags with commas. The menu on each card lets you reorder or remove it.
3. Choose a planned day and an optional deadline, or leave the task in the inbox. Day 0 is the start date. On capture, the earliest planned day or deadline becomes day 0. The other dates keep their distance in calendar days, including across daylight saving changes.
4. **⌘Return** accepts task details or saves the template. Saving a template leaves all current tasks untouched.
5. Choose **Use** to preview a saved plan. Return opens the first template in the list. Set a start date and choose an active project, create a new project or leave the tasks unassigned. Edit any task before choosing **Create** (**⌘Return**). These edits affect this copy only.

For example, set a briefing to day 0 and a review to day 2 with a day 4 deadline. A Monday start gives you a Monday briefing, Wednesday review and Friday deadline. Leaving the review’s planned day off puts it in the inbox with the Friday deadline.

A template holds 1–200 tasks with estimates of 1–1,440 minutes each. Day offsets run from 0 to 3,650. Each task carries its title, notes, checklist, estimate, tags and priority. Copies receive new IDs and unchecked steps. Clock times, reminders, repeat schedules, links and completion history stay with the originals.

Creating a plan saves all its tasks and any new project together. Use **Undo** in the confirmation to remove the batch. If a task has new links, someone has edited a generated record or another task has joined the new project, Daymark keeps the whole batch.

## Manage saved templates

Use the pencil on a template to edit it. The trash button removes the template after confirmation. Tasks you created from it stay in the workspace. If another client updates a template while you edit, use **Save as copy** to preserve your draft separately.

Templates are local SQLite records of kind **taskTemplate**. A full **Save backup** copy includes them. The portable JSON and CSV exports and selective **Recover** action omit saved templates. Created tasks and projects use ordinary workspace records and can travel through the supported export formats. Keep the complete SQLite backup to retain template definitions. See [Portability](Portability.md) for backup and recovery scope.
