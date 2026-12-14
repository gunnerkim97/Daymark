# Pick up work

A task bookmark remembers the next action you chose, one unfinished step and up to four links. It belongs to that task until you clear it or delete the task. Changing projects, closing Daymark or reaching midnight leaves it in place.

![A task bookmark with a next action, a checklist step and links to a transcript, a question and an updated agent run](images/bookmark.png)

## Before switching tasks

1. In **Tasks**, open an unfinished task’s menu and choose **Bookmark task…**. While in Focus, choose the bookmark button beside **Open task**. You can also press **⌘K** and search for **Pick up work**.
2. Check the project tag if two tasks have the same name. Write an action you can begin immediately. For example, “Replay the answer at 08:42. Check the date before sending the caption to Mina.” Select **Choose step…** to keep one checklist item in sight. If your next action is empty, **Use selected step** can fill it. **Use focus note** can copy a short note from this task’s most recent annotated focus session.
3. **Choose links…** offers notes, questions and agent runs, with related items first. Select the exact records you need. In the search field, use the arrow keys and **Return** to toggle a result. **⌘Return** keeps the selection. **Esc** goes back to your previous choices.
4. **Save bookmark** or **⌘S** saves the next action and updates the comparison point. Your task, schedule, checklist and running timer stay as they are. Undo is available in the confirmation.

Each task has room for one bookmark. A repeated task starts its next occurrence without one. The day’s [Briefing](Briefing.md), [dashboard pins](Pins.md) and a [session note](Focus.md) work independently.

## When you return

Select the bookmark icon on **Dashboard** or choose **Pick up work** in the command palette. With one bookmark the detail opens directly. **All bookmarks** lets you search by task, project or next action and limit the list to open tasks. A completed task keeps its bookmark. Reopen the task before editing it.

The next action stays separate from current task information. Badges flag changes in the scheduled day or time, deadline, estimate, stage, number of checklist items or count completed. Hover for earlier values. A completed or removed step has its own status. Updated links compare the current record with the version present when you saved. Opening the link leaves that comparison intact.

- **Open task** edits the original. **Focus** brings the task to the timer without starting a session. Focus shows the next action and puts your selected open step first in its preview. The saved checklist keeps its original order. The Focus button is unavailable while another task or a break uses the timer.
- Each saved link opens its exact record. A renamed note stays linked. A missing note stays marked missing, even if another note has the same name.
- **Clear bookmark** followed by **Remove** removes just the bookmark. **Undo** checks for newer work before restoring it. Deleting a task removes its bookmark too, and undoing the deletion brings both back.
- Turning off Tasks hides bookmarks. Turning off Library, Research or Agents hides that module’s record titles. Editing the next action preserves existing hidden links unless you explicitly remove them.

## Privacy and transfer

The feature records only the actions and links you choose. No browsing history, open windows, clipboard or model requests are captured. The local record stores the action, task and step IDs, a progress and schedule snapshot, and change fingerprints for selected links. The title and body of a linked note or model answer remain on the original record.

[Workspace JSON](Portability.md) includes a **Bookmarks** category. Keep the linked task, notes and questions with it when transferring. Importing a bookmark on its own shows a missing task until its record is restored. References to agent runs remain in the full SQLite backup and are omitted in both workspace JSON and selective recovery. Imports preserve newer local bookmarks. Task CSV and project folder exports exclude bookmarks. An authored next action may itself contain private information.

## CLI and MCP

Use the executable path in [the command guide](CLI.md). Replace the sample IDs and use the version returned by the most recent **handoff show** or **handoff save** for the same task.

    "$DM" handoff list --status open --limit 10
    "$DM" handoff show --task TASK_ID
    "$DM" handoff save --task TASK_ID --ifVersion VERSION \
      --next "Check the quote at 08:42" --step STEP_ID --notes NOTE_ID
    "$DM" handoff clear --task TASK_ID --ifVersion VERSION

**list** accepts open, done, missing or all, plus offset and limit. Use **--project PROJECT_ID** for bookmarks in one project. **show** includes a version even for an open task without a bookmark. The version checks the task and bookmark. An edit to a linked record appears as a change on that link. **save** requires the next action each time. Omit **step**, **notes**, **questions** or **runs** to keep the previous choice. Use **none** for a cleared step or an empty JSON array for a cleared link category.

Read-only clients can see saved next actions, selected task and step titles, and the titles, worker names and status of linked records. Titles may themselves contain private text. No note body, agent response or original prompt is attached by these commands. The API is independent of module visibility. Saving and clearing require write access. These actions never contact a model.

## Design references

[The University of Washington’s account of Sophie Leroy and Theresa Glomb’s research](https://www.washington.edu/news/2018/01/16/task-interrupted-a-plan-for-returning-helps-you-move-on/) informed the prompt to choose a concrete next action when interrupted. [Obsidian Workspaces](https://obsidian.md/help/plugins/workspaces) informed the explicit selection of a small set of materials for resuming a task. Daymark keeps those links tied to original record identities, so changes made during the interruption remain visible.
