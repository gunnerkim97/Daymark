# Split a task into parts

On the Tasks page, open the row menu and choose **Split into parts**. The same action appears beside **Steps** in task details. If the task has unsaved changes that action saves them first. You can also create steps from a reviewed [agent answer](Agents.md), then give each step a time.

1. Select **Equal time** for sessions of roughly the same length. A 91-minute task becomes 31, 30 and 30 minutes. Pick **By step** to assign a session to each unfinished checklist item.
2. Review the titles. Click a title to rename it. Choose **Reset titles** to undo your naming changes.
3. Leave **Find new openings** off to retain the existing schedule. A task in the Inbox remains untimed. A single reserved block becomes consecutive slots. To spread the work over several days, turn on **Find new openings**, choose a starting date and choose a search period.
4. Check the entire sequence before you split. If a part has no space, adjust the period or keep the original schedule. **⌘Return** applies the preview.

## What happens to the original

The original task becomes the last part. Its record ID, notes, milestones, meeting actions and agent history stay connected. Every part inherits the project, tags, priority and deadline. The first part keeps the reminder and existing prerequisites. Each later part [waits for the previous one](Dependencies.md). Splitting preserves the total estimated work.

**Equal time** keeps all checklist items on the last part. **By step** moves each unfinished item to its matching part, with completed items on the final part. The default titles then come from those steps. Each record can be edited and completed separately. The parts count separately in the dashboard and reviews. A missing prerequisite remains visible.

Only open one-time tasks that have at least two minutes and have not already been divided are eligible. A split can contain up to 16 parts. Use **⌘Z** while the confirmation is visible to reverse it. A changed part or a new link from outside the sequence prevents Undo from discarding later work.

## Agent access

Use the same options for both commands. Copy the digest from a ready preview. These commands see Daymark time blocks and saved working hours. Only the desktop app includes Apple calendars.

```sh
"$DM" split preview --id "$TASK" --steps true --schedule true --day tomorrow
"$DM" split apply --id "$TASK" --steps true --schedule true --day tomorrow --digest "$DIGEST"
```

Use `--parts 3` in place of `--steps true` for three equal parts. Omit scheduling flags to preserve the original time. To send titles with commas, supply the `names` array via `--json -`. The [MCP commands](CLI.md) expose the same options.
