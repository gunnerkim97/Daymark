# Run of show

The screening starts at 19:30. At 19:23, there are still ten minutes of audience questions and four minutes of room setup. Can the film start on time?

![Live running order with an overrun before a fixed screening](images/show.png)

## Make a running order

Choose **Run of show → New running order**. Set the local date and start time. Use **Paste cues** to put the following list into an empty draft.

```text
3 House welcome | Jisu
13 Director interview | Mina Cho | Hand the second microphone to the aisle host.
10/5 Audience questions | Jisu
4/2 Reset the room | Stage crew
@19:30 25 Moonlit Harbour | Projection
5/2 Closing remarks | Mina Cho
```

Set the start to 19:00 and **Finish by** to 20:00. Select a row to review its times. Save with ⌘S. The first column is the cue title. Optional speaker and operator notes follow a vertical bar or tab. The leading values are optional.

| Input | Meaning |
| --- | --- |
| `10/5` | Plan ten minutes and keep at least five during recovery. |
| `2:30` | Plan two minutes and thirty seconds. Leaving the minimum blank protects the whole duration. |
| `@19:30` | Keep this cue’s start at 19:30. |
| `@00:15+1` | Choose 00:15 on the day after the scheduled date. |
| Plain title | Use the default duration from the paste screen. |

The **Use meeting agenda** menu appears when Library has meetings with an agenda. It copies each nonblank agenda line as a title, omitting Markdown headings. It leaves discussion, decisions, actions and original notes alone. You can edit the copy before saving.

Use up to 200 cues of one second to twelve hours each. Fixed times must move forward in running order. Choose the following day explicitly with `+1`. A skipped hour needs a different local time. In a repeated hour, the first occurrence wins.

## Test the timing

Choose **Test a delay** alongside a fixed time. Select **Director interview**, then move the overrun to seven minutes. The next fixed start can still be met. At nine minutes the film is two minutes late even after every permitted cut. Uncheck **Audience questions** to see what happens if the interviewee needs the full question period.

![An overrun of nine minutes and a fixed screening time](images/show-delay.png)

The test looks only as far as the next fixed start or finish. It assigns cuts in proportion to the flexible time in each checked cue. With no later deadline, it shows the new finish. The test creates no performance, starts no timer and changes no data.

## Call the show

Choose **Start**. A live show starts its first cue now and keeps the original dates and deadlines. A rehearsal shifts the planned clock and all its anchors together so you can rehearse on a different day. It is preselected for an order dated another day. You can keep several orders and rehearse each one. Only one run can be live in a workspace.

![Floating timer in dark appearance](images/show-operator.png)

| Control | Keyboard | Action |
| --- | --- | --- |
| Go | ⌘Return | End the current cue and start the next. Confirm before a fixed start if early. At the last cue, save the run. |
| Hold or Resume | ⇧⌘P | Freeze or resume the cue countdown while wall deadlines continue. |
| Review cuts | ⇧⌘C | Inspect changes when a deadline is at risk. |
| Float timer | ⇧⌘O | Keep a small operator window above other apps. |
| Add cue in editor | ⌘Return | Insert after the selected row. |
| Move cue in editor | ⌥⌘↑ or ⌥⌘↓ | Move the selected cue earlier or later. |
| Save order | ⌘S | Commit editor changes. |
| Cancel | Escape | Leave a review or editor. |

Go is a manual signal. Use Undo immediately after an accidental Go to return to the previous cue and its original clock. Another operator action closes the undo window. Reaching zero, switching pages, putting the Mac to sleep and quitting the app never advance a cue. Relaunch to resume the current record. Elapsed time includes the time away unless held. Turning this module off closes the panel and hides its entry points. Re-enabling it restores the same state. To finish before the last cue, use **Run → End early**. Unplayed durations stay blank. A run records no Focus session and triggers no sound, projection or network request.

The dashboard follows the active running order. Select a title, timing strip segment or deadline to inspect the corresponding cue. Without a live show it prefers the nearest upcoming approved plan, falling back to the most recent order.

## Recover time

![Reviewed cuts with minimums for questions and room setup](images/show-cuts.png)

The dark part of each segment is protected. The lighter part can be cut. Fixed starts absorb an early arrival as waiting time. If several deadlines are at risk, recovery handles the first late one. Cuts affect only unstarted cues since the previous fixed start. The operator decides when to end the current cue. The software never shortens that cue.

At 19:23 the proposed cuts are five minutes of questions and two minutes of setup. At 19:25 the same limits leave the film **two minutes late**. When less time is needed, choose **Proportional** to divide cuts by flexible seconds, or favor earlier or later cues. Uncheck a row to protect it. The amounts stay fixed during review while the arrival time keeps updating. **Recalculate** refreshes the proposed amounts. **Apply cuts** changes only this run. Use Undo before another operator action to restore the earlier allocations. A change in another window invalidates a stale review or second Go.

## Reuse a rehearsal

Choose **History** to compare recorded lengths with the original plan. The chart starts at zero. Each bar includes holds and the tick marks the planned duration. Ended-early totals cover the measured cues only. Select the durations you want to reuse. Clear **Include holds** to deduct time spent on hold. **Use lengths** shows how the plan and its minimums would change before saving. A fully protected cue remains fully protected. A shorter length can lower its old minimum, shown explicitly in the review. Earlier runs keep their own original names, times and decisions.

![Measured rehearsal durations and original plan markers](images/show-history.png)

## CLI and MCP

```sh
daymarkctl show list --limit 10
daymarkctl show plan --id "$ORDER"
daymarkctl show delay --id "$ORDER" --cue "$CUE" --seconds 540
daymarkctl show live
daymarkctl show runs --id "$ORDER"
daymarkctl show report --id "$ORDER" --run "$RUN"
daymarkctl show propose --note "$MEETING" --start 14:00 --minutes 5
daymarkctl show add --title "Open studio" --day tomorrow --start 10:00 --text '10/5 Questions'
```

The same tools are named `daymark_show_list`, `daymark_show_plan`, `daymark_show_delay`, `daymark_show_live`, `daymark_show_runs`, `daymark_show_report`, `daymark_show_propose` and `daymark_show_add`. Read results support limit and offset. The default page is 50 items with a maximum of 200. Supply `--details true` to include speaker and direction fields in cue results. For a delay, take the cue UUID from the plan. Supply `--protect` with comma-separated flexible cue UUIDs to leave them untouched in the test. A negative allowance means the original plan already needs more time than the permitted cuts can save. Plan days float locally. Scheduled and recorded instants use ISO timestamps.

MCP defaults to read-only. **Propose** previews text or a meeting agenda locally without saving. Use its `meetingVersion` as `--ifVersion` on a subsequent agenda copy. **Add** requires write access and saves a separate draft for approval in Daymark. Tools cannot approve an order, start a show, call Go, hold, apply cuts or modify a live record. The module visibility switch is independent of tool permissions.

## Storage and recovery

Settings → Data & tools → Workspace JSON includes a **Run of show** section for saved orders, drafts and previous runs, including private speaker and direction text. Store exports privately. Import previews add new records only. A matching ID with different content stays local. SQLite backups include the live clock as well. Merging selected content from a backup never imports the live clock. Only reopening the original workspace or recovering the entire workspace file preserves an in-progress run. Delete one run from History or choose **Order → Delete order** to remove the saved order and all its history. Both offer Undo against the reviewed version.

## Design references

[Ontime’s guide to managing delays](https://docs.getontime.no/quick-tips/managing-delays/) describes planned and expected times, and different clock behavior for rehearsals. [Stagetimer’s show timing guide](https://stagetimer.io/docs/show-timing/) explains fixed starts, end-of-show targets and a smaller operator view. Daymark adds per-cue minimums, reviewed cuts across several cues, and selective reuse of recorded durations.
