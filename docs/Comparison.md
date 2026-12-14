# Compare answers and check a synthesis

Open **Agents → Status** and choose **Compare**. If several tasks qualify, choose one from the menu. The filters above the worker cards narrow the available answers. In **Agents → Team**, choose **Compare** on an assignment, pick the two full replies you want to start with, then choose **Choose passages…**.

![Two native answer cards with the word “ferry” highlighted in each passage and separate counts for usage](images/comparison.png)

*The example uses synthetic answers in a temporary workspace.*

To judge a change across several inputs before seeing the model names, use [Blind trials](Trials.md). It can reuse saved replies without sending another request.

## Read the evidence locally

- Choose two to four completed answers from one task or team assignment. If you have more than two, **Choose answers…** lets you adjust the list. Select answers in the order you want their letters assigned. A worker may have received different instructions or notes from its teammates. Use the arrow on its card to inspect the original run.
- Each card initially shows up to 2,500 characters. **Choose passage…** opens the complete reply. Drag across the part you want, or use Shift and the arrow keys, then press Return. The card shows the selected range. You can use a different passage from each reply.
- Press **⌘F** to highlight a phrase, date or number across the displayed passages. Matching ignores case. Hit counts measure wording only. They say nothing about whether two workers agree.
- The token and cost figures cover the original runs in full. A missing measurement stays unknown. The totals show how many answers contributed.

Comparing, selecting text and searching are local. Closing the page discards an unsent selection.

## Ask for a synthesis

1. Choose **Synthesize…** and select one saved [connection](Agents.md). Choose a **Brief**, a **Decision** or **Next steps**. You can add a focus of up to 600 characters.
2. Choose **Review request** or press **⌘Return**. Check the destination and scroll through the full message. Daymark sends its instructions, your focus and the labeled passages. It leaves out the search phrase, worker names, prompts, notes and task details unless they occur in your selected text or focus. A coding CLI may add its own configuration.
3. **Send request** or **⌘S** approves one model request. Provider or subscription charges may apply. Changes to an original or the selected connection require a fresh review. If formatting makes a request too large, select shorter passages.
4. The new [run](Agents.md) opens separately. Expand a source letter to check the exact passage behind a citation such as **[A]**. The model can omit or misattribute evidence. Its recommendations stay in the answer until you choose to save anything.
5. **Compare again** reopens the same passages while the originals still match. Choose a destination and goal again. An identical queued, running or completed request to that connection is blocked. Failed and cancelled requests can be retried. A [follow-up](Threads.md) may include part of the synthesis request and answer in its history.

Synthesis appears in **Runs** and [Usage](Usage.md). Its usage is separate from the original task and assignment. It never replaces an individual worker’s [status summary](WorkerStatus.md).

## Local records

Daymark stores the reviewed prompt, selected passages, result, links and usage with the synthesis run. Deleting an original leaves the quoted passage in that request and marks the original unavailable. Delete the synthesis run to remove that saved copy. Tasks, notes, follow-ups and copies previously sent to a provider are independent. [Full SQLite backups](Portability.md) include these runs. Portable content imports omit agent history.

## CLI and MCP

Use the [bundled CLI](CLI.md) with run UUIDs from the same task or assignment.

```sh
"$DM" worker list --task "$TASK_ID"
ANSWERS="$FIRST,$SECOND"
"$DM" compare show --answers "$ANSWERS" --find "delivery"
"$DM" compare preview --answers "$ANSWERS" --profile "$PROFILE" --goal decision
```

A bare UUID selects the first 2,500 characters or the complete answer if shorter. For a precise passage use the form `UUID:start:count`. Offsets start at zero and count Swift characters, including composed characters and emoji. For example, `"$FIRST:10:80,$SECOND"` skips ten characters and takes the next 80 from the first answer. A range must fit inside the text.

After reviewing the exact message and destination, use the digest with the same ordered selections, profile, goal and optional `--focus`.

```sh
"$DM" compare send --answers "$ANSWERS" --profile "$PROFILE" --goal decision \
  --digest "$DIGEST" --allow-models
"$DM" agent show --id "$SYNTHESIS_ID"
```

The goal values are `brief`, `decision` and `actions`. The default MCP server exposes `daymark_compare_show` and `daymark_compare_preview`. Pass `answers` as an ordered array of strings. Only a server started with both `--write` and `--allow-models` exposes `daymark_compare_send`. Read tools can return private excerpts to the requesting client. A digest checks for changes and does not prove a human reviewed the request. Enable model access only for clients you trust.
