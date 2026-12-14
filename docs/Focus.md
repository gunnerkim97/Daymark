# Focus

Choose **Focus** in the sidebar or use the timer widget on the dashboard. Both share one clock with [Today in the menu bar](Mac.md) and the [command-line tool](CLI.md).

## Keep the timer above your work

Choose **Window → Mini Focus** or press **⇧⌘0**. The small window button in Focus brings along your selected task. The same button in the Today menu opens the current timer. Move the panel by its title bar. Close it to put it away. The clock keeps running.

![Mini Focus showing one active timer, one step, a progress count and timer controls](images/mini-focus.png)

- Check the next open step and use **Undo** in that same row if needed. **End focus** saves elapsed work and leaves the task open.
- The inward arrows hide the title and step for a timer-only view. Use the outward arrows to restore them. Pause and resume from either size.
- The arrow in a square returns to the full Focus page. With no timer running, choose a duration and start work or use the cup for a five-minute break.
- Only one timer runs across Daymark, the menu bar, the floating panel and the CLI. You can switch between them without resetting it.

## Start with one thing

- Choose **Start focus** to work without a task. Pick a preset or adjust the timer by one minute at a time. The app remembers the duration for your next session.
- To use a task, choose **Choose task** and search by title, project or tag. The **Ready today** list offers up to three open, unblocked tasks planned or due today. Choosing one gives you a chance to adjust the time before starting.
- If the task has steps, check them as you work. **See all steps** includes finished steps. Changes update the task immediately. You can undo the last change while its notice is visible.
- Completing a task and finishing a session are separate choices. The timer keeps going when you complete a task. You can finish a session even if the task still has work left.

## Remember a check before work

Control-click a task in Tasks and choose [Before I start](Before.md). A matching check appears above the clock when you select a task. Choose **Why now?** to review the trigger and its evidence. Checking, skipping or retiring a reminder on one task leaves all other tasks alone. You can always start the clock directly.

## Leave a place to return to

**Capture for later** opens [quick capture](Capture.md) without pausing the clock. Use it when a new task comes to mind.

**Add note** saves up to 500 characters with this session. An example might be “Resume at the ferry story on page two. Check the date before sending.” The next time you select the same task, its latest session note appears under the timer. Open focus has its own history.

A note can be saved even if the clock runs out while its editor is open. Find earlier notes under **Recent sessions**. The menu at the end of a row lets you add or edit its note, repeat an eligible session, or remove it. Deleting the session removes its note too.

## Record work after the fact

Choose [**Time log**](TimeEstimates.md) beside **Recent sessions** to compare task estimates or add a finished session by hand. Choose a task, enter the end time and minutes worked, then press **Return**. This leaves the running timer and task status unchanged. A pencil marks each manual entry. Its menu includes **Correct time** while the linked task still exists. These controls require Tasks and Review.

## Take a break

Finish the current session, then choose **Take a break**. Select a preset or choose any length from one to sixty minutes. You can pause or end a break from the app, widget or menu bar. The next session starts only when you choose it.

- **Pause** stops elapsed time. **Resume** continues from the same point.
- With alerts turned on, Daymark schedules a notification for the timer’s expected end. It cancels the pending alert when you pause or finish in the app.
- Running timers use the clock across sleep and relaunch. A finished session counts time up to its target. Pause before stepping away if you want to exclude that time.
- Breaks disappear when finished. They contribute no work minutes to Projects or Review. Work history groups sessions by the local day they finished. Changing time zones can move a session to a different day.
- An active timer survives in the SQLite database. A [portable JSON archive](Portability.md) includes completed sessions and their notes. Keep exported files private.

## Command line and MCP

Set `DM` as shown in the [command guide](CLI.md). Replace the sample identifiers with ones from the preceding output.

```sh
"$DM" focus start --task TASK_ID --minutes 25
"$DM" focus status
"$DM" focus mark --id SESSION_ID --text "Check the second interview" --ifVersion VERSION
"$DM" focus pause
"$DM" focus resume
"$DM" focus finish
"$DM" focus break --minutes 5
"$DM" focus finish
"$DM" focus history --task TASK_ID
```

- The app offers open tasks in its picker. The CLI also accepts a completed task ID when you need to log follow-up work. Starting that session leaves the task complete.
- `focus status` and `workspace today` include `isBreak`, remaining seconds and a record version when a timer is present. The version stays the same while the countdown advances. Pass `--ifVersion` to pause, resume, finish or mark to detect intervening edits. Use `focus mark --id SESSION_ID --clear true` to remove a note.
- `focus history` includes current and finished work sessions. `isManual` identifies entries added by hand. Read-only tools do not write a completion record when a timer runs out. If the app is closed, call `focus finish` or start another timer to close an expired session.
- Connected clients can read session notes through history and status. Limit access to trusted clients. Changing a timer or note through MCP requires write access.

## Design references

[Session](https://apps.apple.com/us/app/session-pomodoro-focus-timer/id1521432881?platform=mac) and [Focus](https://apps.apple.com/us/app/focus-deep-work-timer/id777233759?mt=12) informed the decision to keep task choice and flexible breaks close to the clock. [Focused Work](https://apps.apple.com/gb/app/focused-work-pomodoro-timer/id1523968394?platform=mac) prompted the distinction between capturing another task and recording a short note for next time.
