# Proposals

Ask an agent to rearrange your week, group a set of tasks into a project or add a paragraph to a note. Daymark keeps the draft in a local inbox until you decide. A draft can combine all three kinds of work in one review.

![A task comparison with its linked proofing task and a proposed checklist paragraph](images/proposals.png)

## Try it in the app

1. Open **Proposals → Paste proposal → Try example**. Check the JSON and choose **Check draft**. This preview runs locally and saves nothing.
2. Choose **Save for review** to keep the draft. The sender name is supplied by the draft and is always unverified.
3. In **Pending**, uncheck the first task. The second task now has a missing prerequisite. Choose **Include required changes** or skip the dependent task too.
4. Choose **Review** to inspect the final selection. Nothing changes until you choose **Apply**. A partial decision closes the entire draft. Skipped changes remain visible in History.
5. Open **History** to inspect the receipt. Choose **Undo group** to review a reversal. It restores the whole approved group together. Edits to those records or new links to a created item can prevent undo. To protect work in other modules, a later record containing a created item’s UUID also counts as a link.

The widget count opens all pending proposals. An individual row opens its draft. Search the page by proposal title, row title or sender. In the editor, Command-Return opens the final review. Escape closes it. No keyboard shortcut applies the changes.

Choose **Prepare request** to draft a prompt with a goal and up to 12 optional sources. On narrow windows, use **Add** for this command and for pasting proposals. The prompt includes the selected titles and IDs, task scheduling fields and priorities, and versions for tasks and notes. It omits task notes, tags, checklists and note bodies. Review the full text before sharing it. You can select the text for another client or choose **Open in Agents** to continue in the [composer](Agents.md). Starting a run there can send the prompt to the chosen provider and incur charges.

A completed local agent run can also provide the JSON. Choose **From run** in the empty paste editor to load a recent answer. Ask the agent for one JSON object without a code fence. Review any source data before sharing it with an agent. Proposals never start a model or run commands.

## Connect a client

Choose an [MCP access level](CLI.md) appropriate to the client. Read access can expose private workspace content. Connecting a client to a remote model can send that content off this Mac.

| Server | Proposal access |
| --- | --- |
| `daymarkctl mcp` | List, show status and preview a draft |
| `daymarkctl mcp --propose` | The same reads and one extra tool, `daymark_proposal_submit` |
| `daymarkctl mcp --write` | Also submit proposals and directly change other records through ordinary write tools |

Use [a focused tool list](MCP.md) to limit the available commands. The table describes the default catalog. Focused presets add preview and submission with `--propose`. This grant cannot be combined with `--write` or `--allow-models`. The proposal tools never apply, decline, undo or remove a proposal. Broader write access allows a client to bypass the review workflow with ordinary editing tools. The local CLI has these editing tools too. Only give such access to a client you trust.

## Submit a linked draft

The example uses a new, isolated database. Run it in a separate terminal session so later commands keep using your usual workspace. Use `uuidgen` for a fresh request ID for each new draft in a shared workspace.

```sh
workspace="$(mktemp -d)"
export DAYMARK_DATABASE="$workspace/Daymark.sqlite"
cat > "$workspace/draft.json" <<'JSON'
{
  "requestID": "fbeeb1fd-3801-41ed-8992-b3ff88b51a8d",
  "title": "Prepare a print proof",
  "author": "Studio planner",
  "reason": "Keep the shortlist and the proof in one project.",
  "changes": [
    {"key": "studio", "action": "createProject", "title": "Winter prints"},
    {"key": "select", "action": "createTask", "title": "Choose six photographs",
     "project": "studio", "duration": 35, "tags": ["printing"]},
    {"key": "proof", "action": "createTask", "title": "Print a sample",
     "project": "studio", "after": ["select"], "duration": 20}
  ]
}
JSON
daymarkctl proposal preview --json - < "$workspace/draft.json"
daymarkctl proposal submit --json - < "$workspace/draft.json"
daymarkctl proposal list --state pending
daymarkctl proposal show --id fbeeb1fd-3801-41ed-8992-b3ff88b51a8d
```

The four corresponding MCP names use the prefix `daymark_proposal_` followed by `preview`, `submit`, `list` or `show`. Pass the same object as the arguments to preview or submit. An identical retry returns the existing draft or receipt. Reusing the request ID with different content fails. A receipt includes keys, operations, prerequisites and decisions. Only accepted rows of a currently applied proposal expose destination record IDs. Draft reasons, note excerpts and comparison values stay out of these results. The separate read tools can still read source records.

## Packet rules

A draft is a JSON object of up to 128 KiB with a UUID `requestID`, `title` (140 characters), `author` (72), `reason` (700) and `changes` (1–20 rows). Each row has a unique local `key` matching `[a-z][a-z0-9_-]{0,31}`, an `action` and optionally its own `reason` (300 characters). Put required changes before their dependents. A record can only be written once in a group.

| Action | Required fields | Other fields |
| --- | --- | --- |
| `createProject` | `title` up to 120 characters | None |
| `createTask` | `title` up to 240 characters | Task fields below |
| `editTask` | `id` and `ifVersion` of an open task | `title` and task fields below. At least one real change is required. |
| `appendNote` | `id` and `ifVersion` of a plain note, plus `text` up to 4,000 characters | Adds a paragraph. Meetings, decisions and digests are excluded. |

Read the `version` from `task show` or `note show` immediately before proposing edits. Use it unchanged as `ifVersion`. Omitted fields are preserved. Use an earlier task’s local key for a new prerequisite that is also being edited. Unknown fields, arbitrary record replacements, duplicate targets, cycles and unsupported actions are rejected.

| Task field | Meaning |
| --- | --- |
| `day`, `deadline` | Local calendar dates in `YYYY-MM-DD` format |
| `time` | Start in local `HH:mm` format on a task with a planned day |
| `duration` | 1–1,440 whole minutes |
| `priority` | 0 for none, 1 low, 2 medium, 3 high |
| `tags` | Add up to 12 labels of up to 64 characters each, without a leading `#` |
| `project` | Active project UUID or earlier `createProject` key |
| `after` | Add up to 12 prerequisites by task UUID or earlier task key |

## Conflicts and recovery

Daymark compares the saved source and linked record versions at review and again inside the transaction. Choose **Compare day** to compare the minutes of open work on affected days, including untimed tasks. Each estimate counts on its planned day. Expand a day to jump to the changes behind that number. A changed source blocks the affected edits and their dependents. **Select ready** keeps only unaffected changes. Ask for a new draft against current records to revise the rest. Advisory warnings cover overlapping local task blocks, open prerequisites, work extending past midnight or its deadline and shifted reminders. External calendar availability is outside the review. Existing enabled task reminders follow the saved schedule.

Drafts and receipts may contain sensitive titles, rationale, tags, task links, old and new values, the last 180 characters of a note and the proposed addition. They are included in full database backups. Restore the complete database to recover them with their version history. Portable exports omit proposals and receipts. Approved tasks, projects and notes follow the normal export rules for those records.

Decline a pending draft to close it without changing the work. **Remove receipt** in History deletes that local review record, including the undo option. It leaves approved work and earlier backups intact. A removed request ID can be submitted again. Turning off Proposals hides its page, widget and search results while preserving records. Turning off a source module hides details of proposals using it. Module settings do not revoke CLI or MCP access.

## Implementation and checks

The interaction follows the familiar [review and selective acceptance of agent edits](https://code.visualstudio.com/docs/agents/run/review-code-edits). Daymark compares typed task fields, project creations and appended paragraphs. It keeps linked changes together and stores the approved set in SQLite for a guarded reversal after relaunch.

Run `scripts/check-core.sh`, `scripts/check-cli.sh` and `scripts/check-ui.sh` for isolated tests. For previews, set `DAYMARK_PAGES=proposals,proposalCard,proposalBlocked,proposalReceipt,proposalConfirm,proposalUndo,proposalPaste,proposalGuide,proposalImpact,proposalRequest` and run `scripts/preview.sh proposals 1220 832`. Add `DAYMARK_LONG=1`, `DAYMARK_EMPTY=1` or `DAYMARK_DARK=1` to exercise other states.
