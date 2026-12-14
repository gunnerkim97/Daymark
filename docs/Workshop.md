# Workshop

**Turn a stack of notes into a reviewed task list.** A recipe chooses Library notes, finds actions and sends each group to a project. You can change individual tasks or leave them out before creating anything.

## Prepare follow-ups for two projects

1. In Library, add a meeting note with two actions. Give it the tags *edition* and *press*. In a second note tagged *edition* and *launch*, add a checklist. Try the example below.
2. Open **Studio → Workshop → Sort by urgency → Use template**. In **Notes**, type *edition* in **Note tag**. Leave **Latest matches** on to include new notes next time. To keep a fixed set of note links, choose **Pick by hand**. Open the count beside a note to inspect just its actions.
3. In **Actions**, choose **Open actions**. Check the extracted text against each meeting action number or line number. The meeting discussion stays in Library.
4. In **Routes**, change the first tag to *press* and select your print project. Change the next tag to *launch* and choose a publicity project. Assign an estimate and priority to each rule. Move a rule up or down to break ties. The first matching tag wins. Open a rule’s count to inspect the actions it received before duplicate checks. Choose whether to send unmatched actions to a fallback destination.
5. Name the recipe and choose **Save recipe**. Saving keeps your rules and any picked note links. You can also use a recipe once without saving it.
6. In **Review**, check the groups and estimated time. Use the pencil to change a title, project, estimate, priority or deadline for this run. Uncheck a row to leave it out. **Skipped** explains duplicates and exclusions.
7. Choose **Create** and confirm **Create in Tasks**. The new tasks have no scheduled day. Workshop attaches each approved meeting action to its task, keeps its due date unless edited and puts the displayed owner in task notes. It leaves ordinary checklists unchanged.

```text
- [ ] Reserve the reading room
- [x] Book the photographer
TODO: Send the invitation list
```

Use **⌘S** to save a recipe. Use **⌘Return** to advance a step or open the final confirmation. **Escape** cancels that confirmation.

## Choose the action type

| Type | What it reads |
| --- | --- |
| Open actions | Unlinked meeting actions, empty checkboxes and lines starting with the chosen marker |
| Meeting actions | Unlinked actions in structured meeting notes |
| Unchecked boxes | Empty Markdown boxes and ☐, including list items |
| Marked lines | Text after a literal marker such as *TODO:* or *할 일:* at the start of a line or list item |
| List items | Bullets, numbered items and empty checkboxes |

The line reader skips checked boxes, block quotes and fenced code. It reads one action per line. Always inspect the result when using a custom format. Tag matching ignores a leading #, case and character width. List items and marked lines use the note’s tags for routing. Turn on **Copy note tags to tasks** only if you want those tags on every resulting task.

## Reuse and undo

Choose **Preview** on a saved recipe or click it in the Workshop recipes widget. The widget opens a fresh review without creating tasks. Workshop results opens the latest approved batch and its live tasks. Both views support Glance, Standard and Wide. Tall and Large combine them.

A title that already belongs to an open task starts out skipped. So do repeated titles in one batch. You can edit a conflicting proposal to distinguish it. Workshop also remembers each approved meeting action by ID and each approved plain line by a fingerprint of the note ID and normalized text. Moving a line, changing recipes, renaming a task or deleting a task does not reset that protection. Changing the actual words of a source line can make it a new action.

In **History**, click a task to edit it or use the document button to revisit its source in Library. **Undo batch** removes the approved tasks together and returns their meeting actions to pending. A newer edit, missing task or new reference blocks the entire undo. **Forget batch** keeps the tasks and links, and removes that batch’s undo information and duplicate protection. Deleting a recipe leaves history and approved tasks intact.

## Boundaries and recovery

- Workshop requires Library and Tasks. Enable Projects for project filters and destinations. A source project comes from the meeting agenda or the note’s linked task. Disabling a module preserves its records.
- The picker offers the most recently saved 160 eligible notes, plus older picks. Personal notes, Markdown imports, selections, Library tool notes, examples and structured meetings are eligible. Generated sources, decisions, research, reading digests and notes larger than 1 MiB as stored are excluded.
- Each preview uses up to 25 notes, 4 MiB of note bodies, six ordered tag rules and 400 actions. Approve up to 100 tasks at a time. Narrow the source filter or pick a smaller set if a preview is too large.
- Changes in another window or client can invalidate the preview. Rebuilding uses the latest records and clears one-time edits. Workshop runs locally only on request. It has no model, network, shell, URL action or background schedule.
- A recipe stores its name, literal filter and route settings and any selected IDs. History stores IDs, a timestamp, record versions and one-way action fingerprints. Neither saves note bodies, copied source titles or one-time task edits. Approved tasks are ordinary independent records. Removing their source does not erase them.
- Full workspace backups preserve recipes and history. Use a full backup for recovery. Portable exports can carry approved tasks and notes according to the sections you select. Recipes and history stay local because they depend on exact record IDs and local versions.
- The CLI command **daymarkctl workshop status** and read-only MCP tool **daymark_workshop_status** return counts of recipes, retained batches and approvals in those batches. These counts include approvals whose tasks were later deleted. The tool exposes no IDs or text and cannot preview or run a recipe.
