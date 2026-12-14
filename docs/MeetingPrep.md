# Prepare a meeting

**Which photographs should open the first edition?** Start with one question the group can answer. Daymark can divide the time, put the relevant work within reach and keep the eventual decision and follow-ups in the same [meeting note](Meetings.md).

## Build the agenda

1. Press **⇧⌘M** for a new meeting. You can also open an event in Planner and choose **Start meeting note**. Only the displayed calendar day carries over. Enter your own title.
2. In **Notes**, choose **Prepare agenda** or press **⌥⌘G** while the agenda is empty. Enter a one-line question and choose a duration. The default is 30 minutes, independent of any calendar booking.
3. Optionally choose an active project. Pick up to eight open tasks. A project narrows the task list. When you change projects, Daymark asks before removing incompatible selections from the draft.
4. Use **Decisions** and **Notes** to pick up to eight readings in total. Direct links to the selected tasks and project come first with a **Linked work** label. Other titles remain searchable. Nothing is preselected. The Decisions tab offers current, unambiguous versions from the [decision log](Decisions.md).
5. Choose **Review agenda** or press **⌘Return**. Click a task or reading label for a local preview. **Change choices** or Escape takes you back. **Use agenda** or Return places the agenda and links in the unsaved draft.
6. Adjust any wording or time in Notes. Add discussion, decisions and actions as usual. Press **⌘S** to save the meeting in Library. Saving the note creates no tasks.

For a 30-minute review with readings and open tasks, the initial plan looks like this.

| Minutes | Purpose |
| ---: | --- |
| 5 | Check what the evidence or earlier decisions tell you. |
| 5 | Identify work that needs help. |
| 15 | Answer the main question. |
| 5 | Confirm the decision, owners and deadlines. |

The planner reserves one sixth of the total, rounded down to whole minutes, for each included supporting step and for closing. Skipping reading or open work gives that time back to the main question. Editing the plain agenda text leaves the other times alone.

## Follow through

In the saved note, click a project, task or reading to open the exact record. An earlier decision keeps its chosen version even after someone revises it. **Add action** opens the meeting’s Actions section. Use [Review tasks](Meetings.md#turn-selected-actions-into-tasks) to choose which commitments become tasks. The linked project is the initial destination when it is still active. You can change it before saving.

Use **Links → Agenda → Manage** to detach a task or project. Manage readings under **Related notes**. Removing a link keeps the agenda text and the source record. If a selected source changed before the first save, remove the changed link before saving. You can still edit a saved meeting when a linked task or project is unavailable.

## Local data and transfer

Preparation works without [Apple Calendar](Calendar.md), a model or a network connection. It uses your question and duration. It never reads an event title, identity, time or guest list. Choosing readings and work adds references. The saved agenda contains the time allocations, prompts and your own edits. A later export or agent request that includes the meeting can expose that text.

A [workspace backup or portable JSON archive](Portability.md) preserves meeting structure. Include Notes, Tasks and Projects to carry the matching records. Markdown carries readable text. Project folder exports offer meetings linked to included tasks. A project link alone leaves the meeting out of that export. Deleting the meeting leaves the linked work in place. Disabling Tasks or Projects hides the corresponding controls and preserves the saved data.

## CLI and MCP

The [command-line tool](CLI.md) can prepare the same agenda without saving it. Only the question is required.

~~~sh
"$DM" meeting prepare --question "Which photographs should open the first edition?"
"$DM" meeting prepare --question "Can we approve the proof?" --minutes 45 \
    --project "$PROJECT" --tasks "$TASK" --links "$NOTE,$DECISION"
~~~

Use UUIDs from task, note, project or decision lookups. The duration accepts 10 to 180 whole minutes. The read-only MCP tool `daymark_meeting_prepare` accepts the same inputs with arrays for tasks and links. The caller receives the agenda, time slots, selected record IDs and titles, and decision version numbers. Titles are limited to 240 Unicode scalars. Source bodies, project descriptions and task notes stay out of this response. Use the desktop review to attach the plan to a meeting.

## Design references

[Harvard Business Review’s question-led agenda](https://hbr.org/tip/2020/04/design-your-meeting-agenda-around-questions) informed the single question at the center of the timeline. [Atlassian’s page-led meetings](https://www.atlassian.com/team-playbook/plays/page-led-meeting) informed keeping reading, decisions and actions together. Its [agenda guide](https://www.atlassian.com/blog/teamwork/team-meeting-agenda) suggests allocating time to each topic. Daymark’s specific time split is a starting point you can edit.
