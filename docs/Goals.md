# Goals

Choose **Goals → New goal**. Describe the outcome and select a period of up to 366 local dates. **Try an example** creates an editable draft. Add one to six measures. Select **Create goal** to save. The dashboard shows the first unfinished active goal by end date. Select the gauge or chart for its page. **All goals** opens the list. Press **⌘K** and type a goal’s name to reopen it directly.

![One goal combining pages ready for print, writing days and approved proofs](images/goals.png)

## Choose what counts

| Measure | Example | Calculation |
| --- | --- | --- |
| Manual value | Shorten turnaround from 12 to 4 days | Enter the latest total in **Check in**. A lower target tracks a decrease. Multiple readings on a date use the last entered value for that date. |
| Completed tasks | Approve six proofs | Count tasks finished in the period. Optionally narrow by current project, one tag, or both. A task counts once, even with duplicate tags. Reopening it changes the total. |
| Focus minutes | Write for ten hours | Set a target of 600. Include all finished work or just sessions whose tasks belong to one project. The finish date determines the day. Time is added in seconds before dropping leftover seconds. Breaks are excluded. |
| Habit days | Write before breakfast on 36 days | Link an existing [habit](Habits.md). Reaching that day’s target counts once. Rest, pauses and skipped dates do not earn credit. |

Open a measure to see the records behind it. Select a task, a session’s linked task or a habit day to go to the original. **Draft a matching task** carries the project, tag and deadline into the editor. Check the draft before saving.

## Read the graph

Each arc has equal weight. One measure cannot make up for missing another. Halfway from a baseline of 10 to a target of 2 means a reading of 6. A reading of 1 fills that arc and adds no extra credit. The total is the average of the fractions. A missing or disabled source leaves the overall percentage unavailable.

The trace uses the entire goal period. Select a point or use the arrows to inspect prior readings. Progress reflects current source records. It can move backwards when you reopen a task, change its project or correct a reading. Changing the target recalculates the whole graph. The saved baseline and source remain fixed.

The dashed line spreads the work evenly. **On pace** checks against the proportion of full days elapsed at the start of today. The last day still counts as time available. Weekly figures round the remaining amount up to a whole unit. During the last six days the card shows the total left. These figures describe the rate needed. They do not predict what will happen.

## Check in

Choose a date between the start and today, no later than the goal’s end. Leave an empty field to keep that reading. Add an optional outlook or a note about the next obstacle. Confidence stays independent of the numerical score. Correct a mistake with Undo or remove a check-in in the history. **Archive goal** keeps its history available in the Archived list. Deleting a goal removes its history and leaves its source records alone.

[Backups and workspace JSON](Portability.md) include the goal, its manual readings and private notes. Include the relevant projects, tasks, finished Focus sessions and habits to reconstruct automatic results.

## CLI and MCP

Use the bundled [daymarkctl](CLI.md). Read-only MCP provides list and show. The list omits measurement details. Showing a goal omits personal notes unless requested. Names of measures, filter tags and linked IDs can still be sensitive. **Show** reports the most recent 20 check-ins with the notes option.

~~~sh
"$DM" goal list
"$DM" goal show --id "$ID" --notes true
"$DM" goal add --title "Shorter turnaround" --end tomorrow --name "Editing days" --baseline 12 --target 4 --unit days
"$DM" goal measure --id "$ID" --ifVersion "$VERSION" --name "Proofs" --source tasks --tag print --target 6
"$DM" goal checkin --id "$ID" --ifVersion "$NEXT" --measure "$MEASURE" --amount 8 --outlook confident
"$DM" goal update --id "$ID" --ifVersion "$LATEST" --archived true
~~~

Use the ID, measure ID and latest version from your own responses. Stale writes are rejected. Automatic readings cannot be overridden with a check-in.
