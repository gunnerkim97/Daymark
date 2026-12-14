# Meetings

Choose **File → New Meeting Note** or press **⇧⌘M**. You can also use **New meeting note** in the Library actions menu. Give the meeting a title and check the date. A title is enough to save a draft.

If you use [Apple Calendar availability](Calendar.md), open an event in Planner and choose **Start meeting note**. The draft starts on the displayed day. Daymark leaves the event title, time, identifier, participants and calendar details out of the draft. Starting a note does not change the event.

To [prepare a timed agenda](MeetingPrep.md), choose **Prepare agenda** or press **⌥⌘G** while the agenda is empty. Enter a decision question and optionally link a project, open tasks, previous notes and decisions. Review the plan, then choose **Use agenda** to keep editing before you save.

## During the meeting

| Section | What to capture |
| --- | --- |
| **Notes** (⌘1) | Write the agenda and discussion. Record the decisions separately. The saved note highlights decisions at the top. |
| **Actions** (⌘2) | Type a commitment and press Return. Give it an optional owner or deadline. The owner is a text label. No messages or invitations are sent. |
| **Links** (⌘3) | Add tags, link a context task and choose related notes. You can also type a unique `[[note title]]` in the meeting text. |

Press **⌘S** to save the note, including the last action or tag still in its entry field. This creates no tasks. Reopen it under **Library → Filter notes → Meetings**. Use the pencil to keep editing. If another window changed the meeting, **Save a copy** preserves your edits in a separate note and reuses the original task links.

## Turn selected actions into tasks

1. Choose **Review tasks** in the editor or the saved note. You can use **⌘Return** in the editor. Already linked actions stay out of the preview.
2. Check each action. Duplicate names in the meeting and matches with open tasks start skipped. You can deliberately select a separate new task. If one open task has the same title, **Link existing task** reuses it with its current dates, project and details. You can also use **Link existing task** on an action in the reader to find a differently named task.
3. Optionally choose a project for new tasks. Each new task goes to Inbox with a 30-minute estimate, the meeting's tags, the agreed deadline and a link back to the meeting. Use the task editor to schedule it. An owner label, when entered, appears in the task notes.
4. Choose **Save and link** or press **⌘Return**. The note and selected tasks are saved together. Skipped actions stay available for a later review. If the meeting, destination project or matching tasks change during the review, reopen the preview to check the latest details.

The **Undo** offer reverses the conversion and keeps the meeting text. It removes only unchanged tasks created in that operation. If another person or tool has edited or linked those tasks, the operation stops to protect that work.

## Follow the outcome

Click the task name to open it, or use the circle to complete or reopen it. The meeting shows live project, date and completion information. When the task title or deadline changes, **Original commitment** preserves what was agreed. You can also find the meeting in the task's linked notes.

To track a commitment with someone, link this note from **[People](People.md) → Links → Link → Library**. Choose **Review actions**, then choose **I promised** or **Waiting for** on the actions to record. The meeting and existing tasks stay unchanged.

If a task disappears, its reference stays on the action with a **Task unavailable** label. Choose **Replace** to pick a different task or **Remove link** to return the action to the review list. Neither command edits a task.

A meeting is a [Library note](Library.md). Deleting the note leaves its tasks in place. A complete SQLite backup or [portable JSON archive](Portability.md) retains the editable meeting structure. Include Tasks and Projects for the corresponding live links. Markdown export carries readable sections and local task addresses. Reimporting Markdown gives you a text note. Use JSON to transfer an editable meeting.

## From the command line

Use [daymarkctl](CLI.md) with `meeting add` or `meeting update` to save a note. Use `meeting action` to add a commitment or change an unlinked one. Run `meeting preview --id <note-id>` to review matches. Pass the returned digest and the selected **action IDs** to `meeting apply` using `--create` for new tasks or `--attach` for existing matches. If you previewed with a project, supply the same project when you apply.

The meeting text is available through Library search, CLI and MCP just like other notes. A task-scoped lookup can find a meeting through its context task or any of its action links. Only include meeting notes in a model request when you intend to share their contents with that destination.
