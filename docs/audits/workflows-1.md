# Independent workflow review · first pass

Reviewed the Mac source and four native content captures on 14 December 2026. The captures were `empty2/dashboard.png`, `revision2/tasks.png`, `dark2/planner.png` and `dark2/agents.png` under the local `.audit` directory. The Tasks toolbar aligns with the scope selector and the dark planner has distinguishable hour rules. These checks cover rendered views and Swift action paths. Live clicks, keyboard focus, VoiceOver and notification delivery still need a foreground app check.

## Risks found in the first pass

The first four findings have corresponding changes in the revised source. Use the steps below to check them in the foreground. Menu validation remained open at the time of review.

| Priority | Workflow | Expected behavior |
| --- | --- | --- |
| High | Open a task, change it through the CLI, then delete it from the original editor and undo. `Workspace.deleteTask` saved cached linked notes and restored the original task snapshot. | Check the current task in the write transaction. Warn about a newer revision, preserve any note edits and only restore links that remain unassigned. |
| High | In Review, carry two overlapping blocks to tomorrow and undo. `ReviewPage.carry` checked for conflicts on reversal. A task due today also blocked the entire forward batch. | Preview deadline exceptions before moving. Allow undo to restore prior overlaps while retaining the planner’s stale-record check. |
| Medium | Enter `Call Tom` in Quick Capture. `TaskCapture` lowercased the name, consumed it as tomorrow and left “Call” as the title. | Preserve the name. Accept the explicit word “tomorrow” for scheduling. |
| Medium | Inspect a run that fails before the provider receives a request. `AgentService` recorded the destination during preparation and `AgentDetail` presented it as “Sent to”. | Label it “Destination” unless transmission is confirmed. |
| Low | Disable Tasks, then use File → New Task or ⌘N. `Application` returns silently. Toggle Sidebar also has no visible effect in horizontal mode. | Disable unavailable menu actions or explain which setting restores them. |

## Regression checks from the source review

The following changes appeared during review. Verify these flows after integration.

- **First capture.** Use ⌘N and enter `Read proposal tomorrow 10:00 45m #work +Studio !!` with a new project. Details should preserve Studio as a draft. Cancel should leave no project. Save should create one project and link it to the task.
- **Daily planning.** Open Today from the dashboard and leave Tasks open past midnight. A quick addition should use the new day. Select multiple tasks, narrow the search and change tags. No invisible items should remain selected. Move a task, edit it externally and undo the move. The external edit should survive.
- **Reminders.** Add 60 elapsed reminders and 61 future reminders with varying lead times. The first 60 future trigger times should be queued. The next reminder should enter the queue as time advances. Open a task with a CLI-supplied 55-minute offset and confirm the editor preserves it.
- **Settings and navigation.** Load an older widget order. Newly supplied modules should appear once in the editor and remain reorderable. While Focus is active, the status item should still reach the session. Open a dashboard run, planned task or linked note and check that the intended record opens.

## Agent operator checks

The MCP command path defaults to reads. Model calls require both write and model permissions. The run path checks the selected context against the saved request before sending. External status updates have sequence and terminal-state guards. These checks used source inspection and synthetic local records. No provider, user credentials, calendar access or live delivery was exercised.

## CLI retest

Each fixture ran in a temporary directory with a separate `DAYMARK_DATABASE`. All three cases passed on the rebuilt CLI.

| Case | First observation | Retest |
| --- | --- | --- |
| Add a task in Asia/Seoul with day and deadline 2026-12-15 at 11:00, then read it in America/Los_Angeles. | Both dates shifted to December 14 while the time stayed 11:00. | Both dates stayed December 15 at 11:00. |
| Plan one open task yesterday with no deadline. | `workspace today` reported zero overdue while the Mac predicate included it. | `task list --status overdue` and `workspace today` both returned one. |
| Record two synthetic runs with different connection labels and model `stub`. Each reported four input and nine output tokens. | `usage report` split one model across two keys. | One model totaled eight input and eighteen output tokens. The two connections remained distinct. |
