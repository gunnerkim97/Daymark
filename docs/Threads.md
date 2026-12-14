# Follow a conversation

Open a run from **Dashboard → Agents** or **Agents → Runs**. Choose **Conversation** when the run has a parent or a follow-up. To start a second direction from the same answer, select it and choose **Follow up** again. Each reply has its own worker, status, model and usage.

![Two branches of a photo essay conversation, with a Gemini CLI response and a separate writer waiting for input](images/conversation.png)

*This example uses synthetic requests, answers and activity in an isolated workspace.*

## Move between branches

| Action | Result |
| --- | --- |
| Choose a run | Read its request and answer. A running worker shows its current progress. |
| Choose **From run** | Jump to the parent. Select another follow-up there to change branches. |
| Press **⌥↑** or **⌥↓** | Move one row in display order. Each branch stays together. |
| Choose **Thread** in a narrow window | Open the same navigation list in a popover. Conversations with more than six runs have a filter for titles, agents, models and summaries. |
| Choose **Open run** | Inspect the full activity, attachments and usage. A completed answer can become a note, task or [project plan](ProjectPlans.md). |
| Choose **Back** | Return to the run where you opened the conversation. |

Run numbers show the current reading order. They can change when new replies arrive. Use **Copy link** in the full run to keep a permanent reference. Unrelated attempts on the same task and parallel [team members](Teams.md) stay separate.

## Control what the next worker receives

1. Choose a completed answer and click **Follow up**. Choose a connection and role.
2. In the history row, choose **Review**. Read the requests and answers that will be included. The **Excerpt** label marks a shortened passage. Each request is limited to 1,500 characters and each answer to 4,500.
3. Pick the number of recent exchanges to share. Daymark normally includes up to four. To start independently, remove the history row with **×**.
4. Check the task and notes separately. Follow-ups can carry over those attachments. Removing history leaves attachments in place. The new request uses their current contents. A quoted passage inside an answer can also repeat something from earlier in the conversation.
5. Type the new request and choose **Preview request**. Verify the destination and the full text Daymark gives its adapter. If the reviewed contents or connection change externally before you send, Daymark asks for a fresh preview. Editing the draft clears the old preview.
6. Click **Run** or press **⌘Return** to submit. Reading and preparing a draft stays local. Sending can use a subscription or incur charges. Check the [provider guide](Agents.md) before using a new destination.

**A shorter history applies to that branch.** Suppose the first answer discusses a budget and the second describes a cover. Choose one exchange when asking for a caption from the second answer. The budget exchange stays out of the new branch. Later replies inherit the one-exchange limit. Raising it can include newer exchanges up to the cover request. To work from the budget again, explicitly return to that earlier answer. Review the actual text for quotations and attached material.

## Inspect from the CLI or MCP

Use the [bundled CLI](CLI.md) with a run UUID from `agent list`. Both commands below are read-only.

```sh
"$DM" agent thread --id "$RUN_ID" --limit 25
"$DM" agent preview --parent "$RUN_ID" --historyLimit 1 --prompt "Draft a short caption"
```

- `agent thread` and `daymark_agent_thread` return branch order, parent positions, worker summaries, status and usage. To page through a long list pass `nextOffset` back as `--offset`. Use `agent show` for the full message and answer of one run.
- `followUpIDs` identifies the default exchanges for an eligible follow-up in chronological order. `historyBoundary` describes the stopping point. A missing earlier run shortens the available history. Circular links are flagged.
- `agent preview` and `agent run` accept `--historyLimit` from 1 through 4 with `--parent`. Only the run command contacts a provider and it requires model access.

Run links and history limits live with the existing [agent records](Agents.md) in SQLite. A full backup includes them. Portable content imports exclude agent history. Deleting a run removes its result and usage. Its replies survive, though they lose the path through that run to older exchanges. Notes, tasks and previously sent provider requests are independent.

## Design references

The ability to revisit an answer and explore a second direction draws on [ChatGPT’s September 2025 conversation branching](https://help.openai.com/en/articles/6825453-chatgpt-release-notes) and [Claude Code’s session forks](https://code.claude.com/docs/en/how-claude-code-works). Daymark keeps local links and assembles a bounded set of excerpts for each explicit follow-up.
