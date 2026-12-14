# Choose a connection from past work

Open **Agents → Connections → History**. If you usually ask for short drafts, choose **Writer** and **Under 500 tokens**. Use **Task** to compare work on one assignment. The task picker includes linked tasks while Tasks is enabled.

![Example connection history with separate model samples for Gemini CLI Neon and Carbon, a local model and a removed connection](images/connection-history.png)

These are sample records. In the example, the two Carbon replies took a median of seven seconds. Neon has four timed runs and only three reported output counts. Open the rows to inspect the work before drawing a conclusion from the times.

## Read a card

| Control | What it shows |
| --- | --- |
| Run count | All attempts on this connection, including retries. Each saved connection has its own ID. Renaming one preserves its history. |
| Outcome tags | Completed, failed, cancelled and active counts open their matching runs. Active includes queued, running and blocked work. Failure can mean a local setup problem. |
| Median time | Elapsed time from start to finish for completed attempts with both timestamps in order. The clock includes tool and network time. Times below the stored one-second resolution display as `<1s`. Bars start at zero and share a scale. |
| Sample | Number of usable timings in the selected reply size, out of all completions for the recorded model. |
| Median output | Output tokens reported by runs in that sample. Partial coverage shows a count. A dash means unavailable. An explicit zero stays zero. |

The period includes today and the preceding 6 or 29 days by creation time in this Mac’s current time zone. Choose **All time** for older work. Role, period and task filter the whole report. Reply size affects only the timing sample. **All replies** includes timed completions with no token count. Size ranges require a reported count.

Select a model to see its timed runs. With no usable timings, the row opens its completed runs. Open a run to inspect its original request and result. Use **History** or ⌘[ to go back from the list. For judging the actual answers, see [Compare answers](Comparison.md).

**New run** starts an unsent draft using the saved connection’s current model and the selected role. It leaves tasks and notes unattached. A historical model may differ from today’s setting. Removed connections keep their past results and have no draft action.

## Read the same figures from a tool

Use a `profile` UUID from the first command for the last two.

```sh
daymarkctl connection history --period 30d --role writer
daymarkctl connection models --profile "$PROFILE" --role writer --length under500
daymarkctl connection attempts --profile "$PROFILE" --role writer --length under500 --filter timed
```

The [CLI and MCP](CLI.md) expose these read-only queries as `daymark_connection_history`, `daymark_connection_models` and `daymark_connection_attempts`. All accept a task UUID, period, role, reply size and pagination. `completionRate` is completed divided by completed plus failed. It is absent when there are no such outcomes. `timed` counts completed runs with valid timestamps before the reply size filter. `sampled` counts the remaining timings. `reportingOutput` counts the sampled runs with output measurements.

## Privacy and recovery

Opening history reads the existing SQLite workspace. It makes no provider requests and stores no new records. Tool responses include connection names, model names, IDs and activity times. They omit titles, prompts, answers, error text, endpoints and credentials. External workers and imported sessions stay separate. For estimated usage and its coverage see [Usage](Usage.md).

The full workspace backup preserves the underlying runs. Portable archives omit them. Removing a run removes its contribution. Disabling Agents hides the page and preserves the records.

[How the measurements were chosen](research/connection-history.md)
