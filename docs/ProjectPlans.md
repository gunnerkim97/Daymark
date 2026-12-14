# Plan a project from an outline

Open **Projects → Plan from outline** or search for **Plan from outline** in the command palette. Give the project a name and choose **Try an example** to explore a four-task photo essay. Everything stays in the sheet until you choose **Create project**.

## Start with your own list

Paste one task per line. Plain titles work offline. Here the first two tasks can start right away, and the third needs both before it can begin.

```text
Choose five photographs [25m]
Check the interview transcript [30m]
Write captions [45m] [after 1,2]
Send a proof to the editor [15m] [after 3]
```

| Part of a line | How Daymark reads it |
| --- | --- |
| A title | A new, open task. Use up to 24 distinct titles, each up to 300 characters. Empty lines are ignored. |
| A list marker | Bullets, numbering and empty Markdown checkboxes are optional. Clear checked boxes or remove completed lines. |
| `[45m]` | A whole-minute estimate from 1 to 1,440. `[45분]` also works. Plain titles start at 30 minutes. |
| `[after 1,2]` | Wait for the first and second tasks. Count nonempty lines from 1, regardless of any printed numbering. Put the links last, after the estimate. |

Choose **Keep estimates and links as literal text** to leave bracketed text in your titles. Dates, tags, URLs and commands stay plain text in either mode. Use [batch capture](Batch.md) to interpret scheduling shortcuts for an existing project.

## Ask for a suggestion

Enter your goal in the project name field and leave the outline blank. **Ask an agent…** opens [Agents](Agents.md) with your goal and formatting instructions. Review the connection, message and any context you choose to attach. Only **Run** sends the request. Provider charges may apply. Cancelling the request editor returns to your draft.

Open the completed answer and choose **Save as → Project plan…**. This also works with other completed answers. When there is a list, Daymark extracts its lines and tells you if it omitted surrounding text. Otherwise, trim the proposed text to the tasks you want. The sheet shows at most 24 lines. For answers larger than 64 KiB, paste a smaller selection.

Select **Keep a link to this run** to add a **Source run** shortcut to the project. It stores the run ID. The prompt and answer stay in Agents. Creating a project never runs the tasks or sends another request. You can use the outline without Agents whenever Projects and Tasks are enabled.

## Edit, review and save

1. Choose **Edit tasks** or press **⌘Return**. Edit a title directly. Select the time to change it. Use the row menu to reorder or remove tasks. Links follow the original tasks even when their numbers change.
2. Choose **Add prerequisite** to select earlier tasks. To build a simple chain, start with no links and choose **Link in list order**. **Clear links…** removes every dependency in the draft.
3. Choose **Milestone** to set a target date. Each target appears as a diamond on the [project timeline](Projects.md). The task keeps an open schedule.
4. Choose **Review plan** or press **⌘Return**. Check the names, estimates, links and dates. Select a row to edit it. Use **Back** or **⌘[** to return to a previous step. Changing the original outline prompts you before replacing your task edits.
5. Choose **Create project** or press **⌘S**. Daymark saves the project, milestones and tasks together. Each new task starts unscheduled. Use [Planner](Planner.md) when you want to reserve time. [Prerequisites](Dependencies.md) determine which tasks are ready.

A project name must be unique, including archived projects, with at most 150 characters on one line. If the source run changes during review, reopen the latest answer before creating the project.

Use **Undo** or **⌘Z** while the confirmation is visible. Daymark keeps the project and its tasks if another edit or link would be lost, including a new dashboard pin. Deleting the project later leaves the tasks unassigned. Drafts disappear when discarded or when the app quits.

[Workspace JSON](Portability.md) includes task links and milestone dates. Project links to agent runs stay local. A complete SQLite backup keeps those links and the run history. Import and selective recovery skip incoming run IDs and preserve any link already saved on a local project. A source shortcut appears only when Agents is enabled and the original run is available. A task CSV omits links and project milestones.

## Local tools

Choose the executable and workspace in [the CLI guide](CLI.md). Preview with plain text or use `--run "$RUN"` for a completed answer. The following example uses standard input so the outline can span multiple lines.

```sh
"$DM" outline preview --json - <<'JSON'
{
  "name": "Photo essay",
  "text": "Choose photos [25m]\nCheck transcript [30m]\nWrite captions [45m] [after 1,2]",
  "milestones": ["3=2027-03-14"],
  "color": "teal"
}
JSON
```

Read the returned rows, counts and estimate. To create the project, repeat the same inputs with `outline apply` and add the preview's `digest` field to the JSON. A changed proposal requires a fresh preview. When both `run` and `text` are present, the text supplies the edited list. Set `linkSource` to true to retain the run ID, or `literal` to true to keep bracketed text.

MCP exposes `daymark_outline_preview` by default. Applying requires `--write` and the matching digest. Neither tool invokes a model. The digest checks the reviewed contents and source version. A write-enabled client can request both operations, so clients should ask you to approve the preview before applying.

## Design and verification

[Asana Smart Projects](https://help.asana.com/s/article/smart-projects) separates generation from project creation. [Todoist’s guide to AI assistants](https://www.todoist.com/help/todoist/todoist-and-ai/connect-todoist-to-an-ai-assistant-xMSzFfHng) describes reviewing drafts and choosing read-only access. Daymark gives pasted lists and generated suggestions the same editable preview, with separate keyboard shortcuts for review and creation. The target date uses the same diamond as the project timeline, a familiar convention in [Asana Timeline](https://help.asana.com/s/article/plan-and-execute-projects-with-timeline).

Run `make check` for core, CLI and MCP cases. Use `DAYMARK_PAGES=planOutline,planTasks,planReview scripts/preview.sh plans 620 620` to inspect each stage. The offscreen events in `scripts/check-ui.sh` exercise the example, row editing, repeated ⌘Return, creation, reopening the database and Undo. These checks use disposable data and never contact an agent.
