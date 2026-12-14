# Working with a team

Use **Agents → Team** when the same task would benefit from independent perspectives. Each member has a name, a role, a saved connection, standing instructions, a reusable request and a preferred focus for its opening sentence. Two members can share the same connection. Each still starts a separate model request.

## A first assignment

1. Add a connection in **Agents → Connections**. Alternatively, choose **New connection** inside the member editor. See [Agents](Agents.md) for local servers, API keys and coding tools.
2. In **Team**, choose **Planner**, name the member “Production planner” and keep the example request. Choose **Next action** for the summary. Save the member.
3. Add a **Reviewer** named “Proofreader”. Ask it to find missing approvals, dates and names. Choose **Open question** for the summary.
4. Open a task’s actions menu and choose **Delegate to team**. Select the two members. Write a shared request such as “Help me send the first proof to the printer by Thursday.” You can also start in **Team → Delegate** or search for **Delegate to team** with ⌘K.
5. If the planner needs a private budget note, use **Choose notes**. Turn on **Include notes** only for the planner. Leave it off for the proofreader.
6. Select **Review requests**. Check each member’s connection, model, destination and attachments. Expand **Full message** on each card to read the exact text Daymark gives its provider adapter. Use **Back** to make changes or **Cancel** to leave without sending.
7. Choose **Run 2 requests** to approve this assignment. When two answers have arrived, choose **Compare** to read them together. Use the arrow on a card for the full run, usage and follow-up controls. Choose **Summaries** to return to the live activity cards.

## What gets shared

- Every selected member receives its own role, reusable request, instructions and summary preference. It also receives the shared request and any selected task, including the task description and checklist. Remove the task to send only the request and any chosen notes.
- A member gets the selected notes only if **Include notes** is on for that member. Each recipient with access gets the same selected set. Make separate assignments to send different subsets. A run never receives another member’s answer automatically.
- Daymark supports up to four members per assignment, one task and six notes. Each task and note is excerpted at 6,000 characters. The reusable request and the shared request can each contain up to 6,000 characters. Working instructions can contain up to 3,000.
- Members use the saved connections and credentials described in [Agents](Agents.md). A coding tool may add its own configuration. Requests may count against a subscription or incur provider charges, including when a run is interrupted.
- Before queuing an assignment Daymark rebuilds every request in one transaction and compares the connections and messages with the preview. A changed selection or payload requires a fresh review. Each queued run checks its destination and content again before contacting its provider.

## Reading progress

The **Team** page groups cards by assignment. Use **Assignments** to revisit earlier work. **Agents → Runs** groups by task and lets you find a saved member by name. The dashboard opens the same run record. The status and summary belong to that member alone. Progress messages depend on the provider. The summary preference asks for a particular opening sentence and the model may choose different wording.

Click the stop button on an active card to cancel just that run. Other members continue independently. Review costs and token counts under **Usage**. Connection totals remain grouped by the actual connection even if several members share it. A missing token count means the provider supplied no complete measurement.

## Changes, retention and recovery

Editing or removing a member leaves already approved runs and their names intact. Removing a connection leaves the member in place. Choose another connection before delegating again. **Run again** and **Follow up** in a result start individual requests. To reuse a team, return to **Team** and start a new assignment.

Member definitions and approved requests live in the local SQLite workspace. The full SQLite backup includes definitions and run history. Keychain credentials are separate. Portable content imports and CSV files exclude team profiles and agent history. Preserve the original SQLite backup for full recovery. See [Portability](Portability.md) for its scope. To remove stored requests and results, delete the corresponding runs in Agents. Copies previously saved as tasks or notes remain separate.

## Check the assignment from another tool

The [CLI and MCP server](CLI.md) can read the same member and assignment IDs. Use the member ID from the first command, then the returned run’s `teamBatchID` to see its siblings.

```sh
daymarkctl agent team
daymarkctl agent list --member "$MEMBER_ID"
daymarkctl agent list --batch "$BATCH_ID"
daymarkctl usage report --batch "$BATCH_ID"
```

These reads do not contact a provider. The roster lists role, summary preference and connection ID. Individual runs retain the approved request and output. Only connect trusted clients to the workspace.

## Compare the results

[Compare two to four replies](Comparison.md) for the same task or team assignment. Select exact passages, highlight a phrase locally and optionally review a synthesis request. Each original run keeps its own history and usage.
