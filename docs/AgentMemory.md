# Project memory for agent runs

A briefing helps a new agent pick up a project without replaying every conversation. Automatic briefings and end-of-run handoffs start off. A normal request still works with Memory disabled.

## Send a project briefing

1. In Memory settings, enable Memory, Projects, Tasks and the source types you want to share. In **Agents & tools**, turn on **Allow automatic briefings for approved destinations**. Choose an estimated limit of 500, 2,000 or 8,000 tokens.
2. Open **Agents → New run**. Select a saved connection and attach a task that belongs to the project.
3. Under **Project memory**, choose **Review access**. Check the project, provider, model, destination and eligible sources. **Approve for this project** applies to that connection and project. It sends nothing.
4. Write the request. With **Include** enabled, **Review request** finds project evidence locally. Expand **Source and match** to inspect each source and the reasons for its selection. Uncheck any excerpt you want to leave out. Daymark recalculates the estimate without filling the space with other excerpts.
5. Read **Exact message**, then choose **Send request** or press **⌘↩**. This is the logical message sent to the transport. Each provider formats its own API payload or command input. Model charges and the provider’s retention rules can apply.

For one request without a briefing, switch off **Include**. To withdraw standing access, choose **Manage** and revoke this project or all projects for this connection. Saving the connection again, changing credentials through Daymark or saving Memory settings invalidates earlier approvals. Coding tools use their active account and, when the saved model is blank, their current default model. Check these in the CLI before sharing sensitive context. A saved profile cannot identify sign-in changes inside another app.

A missing, unassigned, private or excluded task cannot grant workspace-wide access. Selected diary entries and earlier runs are eligible only at the revisions approved as Memory sources. Material you attach directly to an ordinary request is still part of that request. Unchecking a Memory excerpt leaves your own prompt, task, notes and any chosen conversation history intact.

## Try the ordering first

[Briefing priorities](MemoryPriorities.md) lets you rehearse an example, raise or lower the rank of an eligible claim, and compare the resulting evidence before saving a project preference. The actual review still uses your task, draft and live authorizations.

## Review the evidence afterward

On a finished run, **View briefing** shows the available evidence and the input token count if the provider reported it. The estimate covers the additional evidence. Reported input covers the entire model request and may include provider overhead.

For a briefing with changed evidence, **Review changes** opens the matching [receipt in Memory](Memory.md#check-an-earlier-briefing). It shows current corrections, flags conflicts and withholds unavailable lines.

A preview creates no run or receipt. During dispatch Daymark rechecks the saved destination, grant, project, source versions, trust, conflicting evidence and exact message after credential lookup. A changed selection stops the request. A receipt records preparation for dispatch. A failed or cancelled request can have a receipt even if delivery was never confirmed.

The saved prompt stays as written. Follow-ups use the selected branch and can request a fresh briefing. An agent can quote evidence in its answer, and that answer can enter normal conversation history. Review history before forwarding it to a different destination.

## Return with a connected client

A client that still has the exact previous briefing can request [only fresh lines](MemoryTools.md#reuse-exact-lines-while-asking-a-new-question) for its next question and verify the result. Daymark’s ordinary agent composer still prepares a complete, reviewable message. Switching providers never silently supplies a previous agent’s context to the new one.

## Keep a useful outcome

In Memory settings, enable **Memory entries** under **Sources** and **Offer a handoff when a run finishes** under **Agents & tools**. Open a completed or failed ordinary run and choose **Propose outcome**. Write a short outcome or choose **Use passage** after approving this exact run as a Memory source. A selected passage can prefill an editable relationship. A citation copies its words into the saved proposal.

| Form choice | Stored class | Example |
| --- | --- | --- |
| Fact | `semantic` | The printer requires a 3 mm bleed |
| Event | `episodic` | The studio delivered four bound samples |
| Method | `procedural` | Review the spine against a folded dummy |
| Preference | `preference` | The editor prefers bilingual captions |
| Decision | `decision` | The team chose uncoated stock to reduce glare |
| Failed attempt | `negative` | The gloss proof obscured shadow detail |
| Next step | `prospective` | Send the final colour chart to the printer |

**Save proposal** records the edited text, the run ID and any selected citation. It does not call a model. A separate human decision in Memory is required to confirm it. New project briefings exclude pending proposals and speculative associations. They label inferences and conflicts. A run without a project can produce a general proposal, which stays outside project briefings.

A cited proposal loses its source-backed retrieval path when the approved revision changes or disappears. The saved text and copied quote remain until you remove the proposal in Memory. Deleting a run or turning off a module preserves independently saved outcomes.

## CLI and MCP

To give tools access, enable **Allow clients to read memory tools** under **Agents & tools**. A configured tool project must match the selected task’s project. Command-line previews require the same project and connection approval as the desktop. Supply the UUIDs and prompt in shell variables.

```sh
daymarkctl agent preview --profile "$profile" --task "$task" --prompt "$prompt" --memory true
```

Review the returned message and destination. A client with model access can submit a matching digest. This next command contacts the chosen connection.

```sh
daymarkctl agent run --allow-models --profile "$profile" --task "$task" \
  --prompt "$prompt" --memory true --digest "$digest"
daymarkctl memory explain --receipt "$memoryReceiptID"
daymarkctl memory changes --receipt "$memoryReceiptID" --budget 500
```

An MCP server must expose `daymark_memory_session_start` alongside the requested agent tool. A read-only server can preview but cannot send. Sending requires `--write --allow-models` and `daymark_agent_run`. The digest protects reviewed content from changing. It cannot prove that a human read a client’s preview. Give model access only to clients you trust.

A task-scoped lookup requires a task in an allowed project. Without one, omit the task and choose the desired scope explicitly. Use `memory search --hops 0` for a narrow lookup without graph expansion, `memory evidence` to fetch a citation or `memory session_start` to get a standalone project briefing. Workers with separate proposal permission can leave a reviewed handoff using `memory session_end`. See [the study and implementation notes](research/session-memory.md).

## Storage and recovery

Workspace backups include the local authorizations and saved proposals. Treat a backup as private. API keys remain separate. A grant is usable only when the saved profile version, policy and project still match. Review or revoke permissions after restoring a workspace. The portable content archive omits the grants.

The pending run stores selection IDs, versions and scores temporarily. After dispatch, only the receipt reference remains on the run. The removable Memory catalog retains up to 1,000 receipts. It keeps ranking information and hashes of the rendered lines without copying the query or evidence prose into the receipt. Clearing the index, changing source settings or evicting an older receipt can make the original briefing unavailable. A citation with changed evidence or a changed rendered trust label is omitted instead of being silently rewritten.
