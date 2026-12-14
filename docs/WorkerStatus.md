# Follow work by task

Choose **Agents → Status**. Filter by task or worker, then choose **In progress**, **Needs you** or **Finished**. The task menu includes tasks with recorded runs. The task link opens the original item, and **Open run** shows the complete request, reply and usage. From a group in Runs, the **Status** link narrows the cards to that task. The same action appears in the task’s menu once a worker is linked.

Every card belongs to a single run. The upper label is the team member’s name when available, or the connection or external worker name. The role, run state, linked task and activity are separate. Expand the activity count for up to 32 changes. Activity shows what was reported. A worker can continue without reporting progress. In particular, [terminal hooks](AgentHooks.md) may identify only a tool or a lifecycle event.

Use [the Mac menu bar](Mac.md) for a list of active workers, a waiting count and shortcuts into this task’s status.

## Ask for a short interpretation

For an opted-in external worker, **Review question** opens its [original question](Questions.md) and any recipients asking about the same choice. A reply and a model interpretation are independent.

1. On one card, choose **Summarize…** and select a saved connection. The summarizer can differ from the original worker. For instance, choose a local server to review updates from a coding tool.
2. Choose **Main finding**, **Next action**, **Open question** or **Decision needed**. A saved team member supplies the initial preference.
3. Daymark includes the latest eight reported updates at most, limited to 300 characters each, the current state and an update counter. Summaries can already contain part of an answer, personal details or error text. The original prompt and output are optional excerpts. The underlying task, notes, other workers and prior conversation are never attached automatically.
4. Choose **Review request** to read the actual message and destination. No model call has occurred yet. **Run summary** sends one request. Check the connection’s privacy and pricing before continuing. The CLI or server may add its own context.
5. The card keeps the latest reported update visible while the summary runs. A completed model summary appears separately. Check the original report before relying on it. If fresh activity arrives, the old summary becomes a link marked **Earlier summary**. It will not be shown as a current answer.

If the worker, message or connection changed since preview, go back and review the new version. An identical request to the same connection for the same update is rejected while pending or completed. You can retry a failed or cancelled request. Changing emphasis can issue another billable request.

The summary has its own run under **Runs** and its own measurement under [Usage](Usage.md). It is independent of the original task, so it stays out of that task’s usage subtotal. Review its full text or cancel the summarizer from its run. The original worker is unaffected. Daymark saves the prompt, included excerpts, output, metadata and source link locally. Full database backups include them. Summary runs do not become new workers in Status.

## CLI and MCP

```sh
"$DM" worker list --task "$TASK_ID" --active true
"$DM" worker preview --id "$RUN_ID" --profile "$PROFILE" --goal decision
"$DM" worker summarize --id "$RUN_ID" --profile "$PROFILE" --goal decision \
  --digest "$DIGEST" --allow-models
```

Use the digest from the reviewed preview. The optional `includeRequest` and `includeResult` flags default to false. Supply the same flags, profile UUID, worker UUID and goal when executing. Valid goals are `outcome`, `nextAction`, `uncertainty` and `decision`. List and preview work through read-only MCP. Summarize requires explicit model access. See [CLI permissions](CLI.md) before connecting an external client.

## Compare the results

[Compare two to four replies](Comparison.md) for the same task or team assignment. Select exact passages, highlight a phrase locally and optionally review a synthesis request. Each original run keeps its own history and usage.
