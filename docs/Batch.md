# Add a list of tasks

Press **⇧⌘L** or choose **File → Add a List of Tasks**. In Tasks, the project menu also opens this sheet with your current project as the default. Paste one task per line or start with **Try an example**. The original text and the review stay on this Mac. Nothing is written to your task list until you choose **Add**.

```text
- [ ] 인터뷰 정리 tomorrow 10:00 45m #writing !!
  - [x] Check the transcript
  - [ ] Choose two quotes
- [ ] Send the proof 15m
- [x] Book the studio
- [ ] Send the proof 15m
```

In this example, **Review list** proposes two open tasks totaling one hour. The first task has two checklist steps, with the first step already checked. The studio booking and repeated proof are skipped. You can include either as a new open task.

## What the preview means

Each task uses the [English and Korean shortcuts](Capture.md) from quick capture. Open the question mark beside **Read shortcuts** for a short reference.

| Input | Preview |
| --- | --- |
| Plain text, numbered lines or Markdown bullets | One task per top-level line. Blank lines keep their original line numbers. |
| Indented lines | Steps on the previous task. Deeper levels become steps in reading order. Step text stays literal. |
| `[x]`, `[X]` or a checkmark | A checked task starts skipped. A checked step keeps its completed state. |
| `today`, `tomorrow`, `2027-05-14`, `내일`, `다음 주 금요일` | Planned calendar day. |
| `due Friday`, `금요일까지` | A whole-day deadline. A deadline alone leaves the task in the Inbox. |
| `every Monday`, `매주 월요일` | A weekly task. Completion creates the next occurrence. |
| `10:00`, `45m`, `2h` | Start time or estimate. A start time alone uses today. An omitted estimate uses 30 minutes. |
| `#writing`, `!!` | Tag and medium priority. Use one to three exclamation marks. |
| `+Studio`, `+"Field journal"` | A single active project with the matching name takes priority over the default project. An unknown or ambiguous project needs review. |

Turn off **Read shortcuts** to keep dates, tags and project names in titles. List markers and indentation still organize the tasks. A line made entirely of shortcuts stays a literal title. For a project name with spaces, put double quotes around the name or use **Default project** in the editor.

A match has the same title, project, planned day and start time. Title comparisons ignore capitalization, repeated whitespace and differences such as full-width Latin characters. Tags, priority, steps, duration, deadline and repeat rule can differ. Daymark checks existing open tasks and earlier suggestions in this list. Including a match always creates another task and preserves the original.

## Review and save

Use **Selected** or **Skipped** to inspect each group. The menu beside the filters can restore suggestions, include all available tasks, clear the selection or refresh matches. Select a pencil to change a title, read it literally, move it to another project or edit the checklist. Add `[x]` before a completed step. **Update preview** returns to the list. A warning requires an edit before that row can be included. If editing one task clears a duplicate warning on another, the other task stays skipped until you include it or choose **Use suggested selection**.

| Key | Action |
| --- | --- |
| **⌘Return** | Review the input, update one edited task, or add the selected tasks on the review screen. |
| **↑** or **↓** | Move between visible tasks. |
| **Space** | Include or skip the current task. Open the editor if it has a warning. |
| **→** or **←** | Show or hide the current checklist. |
| **Return** | Edit the current task. |
| **Esc** | Cancel an edit or close the sheet. |
| **⌘Z** | Undo the complete addition while the confirmation is visible. |

Daymark checks the proposal again before saving. If the day changed at midnight, a matching task appeared, or a project changed, choose **Refresh** and review the new selection. Saving writes every selected task together. Undo keeps the whole group if a task gained a link or someone edited it. A saved task is a normal Daymark task included in [backups and portable archives](Portability.md). Closing the sheet discards unsaved text and selections.

One list accepts up to 200 tasks and 1,000 steps within 512 KB. Each title can contain up to 8,192 characters.

## CLI and MCP

Use [daymarkctl](CLI.md) with the same local workspace. The command below previews a list. Review all pages and keep the returned digest.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
tasks='Plan the issue tomorrow 45m
  - [ ] Draft a headline
  - [x] Confirm print date
Send the brief 15m'
"$DM" batch preview --text "$tasks"
```

To save, use `batch apply` with the same text and options and the reviewed digest. Supply `--project UUID` for an existing default project or `--shortcuts false` for literal titles. The optional `--lines 1,4` selects exactly those source lines. On the example above, lines 2 and 3 are steps and cannot be selected separately. A selected line with a warning makes the proposal ineligible. Repeating the preview with a different selection produces a different digest.

MCP exposes `daymark_batch_preview` in read-only mode. `daymark_batch_apply` requires write access. For JSON arguments, provide selected line numbers as an array of strings such as `["1", "4"]`. CLI and MCP text arguments also have a 240,000-character limit. A successful apply returns each source line and its new task ID. The desktop Undo action is available for lists added in the app.
