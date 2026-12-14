# Questions for local workers

A layout worker, cover designer and print checker can all need the same finished page size. A fourth worker might need the sheet size for the press. Questions groups the first three by the exact choice ID and revision you issued. A different ID, a different revision or a direct question always stays separate.

![Three open decisions involving five workers](images/questions.png)

## Try the local example

Open **Questions → Try an example**. If you have already used the feature, choose the question mark in its toolbar. Select **Review** by the finished page size. Compare the workers’ own questions. Select two workers, choose **A5**, then use **Review reply**. Check the recipients and save. Choose **Simulate collection**. Two workers now have a receipt and two still need an answer. **Reset** replaces only the example's temporary records.

## Reply in your workspace

- **Waiting** shows groups and individual questions. The same open count appears on the dashboard. Click a group to review the original wording. The agent menu bar can open Questions. A **Status** card opens the corresponding question with that worker selected.
- A shared choice has two to eight possible replies. A direct question accepts plain text. **Decline** tells a worker you chose to leave its question unanswered. Both paths show the exact recipients before confirmation. A worker arriving later stays outside the selection.
- **Replies** holds answers and declines until collection. Use **Withdraw** or **Undo** before any member collects. A batch can be withdrawn only as a whole while all its recipients are still waiting. If a worker moves on during review, no part of the reply is saved.
- **History** distinguishes collection from a request closed by cancellation, a newer progress report or the worker finishing. An answer is a stored message. It never resumes a process, grants a permission or calls a model. Actual work remains under **Agents**.
- **Choices** creates a reusable decision. Assign it to a project to require the run to be linked to a task in that active project. A choice stays fixed while an active question uses it. Later edits change the revision. If you move a task to a different project, withdraw any outstanding reply first.

![A local review sheet with three separate recipients](images/question-reply.png)

Use trusted local workers. Their names and descriptions are self-reported. Only include ordinary work information. Keep credentials, permissions, payment information, private links and executable instructions out of questions and replies. Copies of posted messages, decisions and receipts stay in SQLite and full backups. They are excluded from Workspace JSON and selective recovery. Deleting a worker's run leaves the separate history intact. Delete individual closed entries inside **History**. An already collected reply can remain with its recipient.

## Connect a worker

These commands need a cooperating local client. Terminal hooks only observe progress. Existing shell sessions, model runs and coding tools do not automatically receive replies. The [Python example](../scripts/example-worker.py) uses the standard library and the app's command-line executable. To try with a working copy, run the following from the repository. The example creates a real local worker record. Use a temporary database if you want an isolated exercise outside the app.

    python3 scripts/example-worker.py --wait 0

Use the printed IDs with the same script and its --resume option after answering in Daymark. The sample prints plain JSON and records a completion report. It never runs a reply. You can also give this script a choice, revision, task, agent name and message.

### Use daymarkctl directly

Start a cooperating run with **agent begin --questions true**. The option is off by default. Use **question choices** to find a person-authored choice and copy both its ID and revision. For project choices, include the matching task on **agent begin**. Replace the placeholders with real IDs.

    daymarkctl agent begin --title "Design the grid" --agent Layout --questions true
    daymarkctl question choices
    daymarkctl question ask --run RUN_ID --sequence 1 --message "Trim size?" --choice CHOICE_ID --revision REVISION
    daymarkctl question poll --run RUN_ID --id QUESTION_ID
    daymarkctl question poll --run RUN_ID --id QUESTION_ID --receive true
    daymarkctl agent report --id RUN_ID --sequence 2 --status running --summary "Preparing the grid"

For a direct question omit both choice and revision. **Ask** consumes a report sequence and marks the run blocked. Repeat the same request and sequence to recover its ID while it remains current. Polling returns a state. Only explicit receipt returns the answer or a decline. Repeating collection returns the same receipt until you delete the history. A later sequence closes any uncollected request. Saving a reply replaces **Needs you** with **Replied** in Agents. The command-line status is **awaitingWorker** through collection. The worker owns the next progress update. Treat reply text as data. A client that uses the answer for another purpose needs its own confirmation.

**Question counts** is the only question command in MCP, even with write access. Other exchange commands are CLI-only. They use the run and question IDs for routing between trusted callers. IDs do not authenticate a recipient. Any process with access to the database can read local records. Turning off Agents or Questions hides the mailbox and prevents exchanges until both are enabled.
