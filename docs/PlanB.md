# Plan B

A call will take half an hour, either at 10:00 or at 10:30. You’ll find out at 09:45. What can you start at nine and still finish everything?

Open **Plan B** in **Projects & people**. Choose **Try the call example** and **Save comparison**. On a free morning the example leaves 09:30–10:00 busy. Artwork must finish by 10:30, captions by 11:00. Each needs 30 minutes.

| Start at 09:00 | Call at 10:00 | Call at 10:30 | Outcomes covered |
|---|---|---|---:|
| Artwork | Captions at 10:30 | Captions at 10:00 | 2 of 2 |
| Captions | Artwork would finish late | Artwork at 10:00 | 1 of 2 |

Select a first action to see the actual schedules. The dashed line marks the decision. Both rows share all the same work before that line. If a task runs past the line, its whole block is committed. **Wait for decision** appears when waiting still leaves a possible schedule.

## Try an incompatible pair

In **Edit → Tasks**, expand **Exclude starts** for Captions and select 10:00. Save. The early call needs Artwork first. The late call needs Captions first. **No common start** means each day works on its own but no single sequence before the decision works for both.

Try restoring 10:00 for Captions or moving the decision to 08:45. Each button opens an edited draft. Save to test the change, or press Escape to keep the original. With the earlier decision you can wait and choose after the call time is known.

## Make a comparison

1. Choose **New comparison** and name the uncertain event. Set one local day, the planning window and when the time will be known. Choose two or three possible starts for the same event. Each alternative must begin at or after the decision and fit inside the window.
2. In **Tasks**, enter private draft titles or choose existing tasks. A draft becomes an ordinary task only after approval. Linked tasks keep their estimates, reminders and existing details. Tasks must be open, untimed, undated or assigned to that day, and within their deadlines. Held, repeating, private, excluded and active or paused Focus tasks are ineligible.
3. Set a **Finish by** time for each task. Under **Exclude starts**, select any quarter hours when that task cannot begin. These limits are local to the comparison. One task occupies one continuous opening.
4. Under **Busy periods**, enter other unavailable times. The buffer adds a minimum gap between tasks and around existing bookings, manual busy time and the uncertain event. The desktop also uses [Planner](Planner.md), [work hours](WorkHours.md), protected breaks, prerequisites, overnight blocks and authorized [Calendar](Calendar.md) availability. A task cannot move another booking.
5. Save and select a first action. The **Fits** column counts the event times compatible with the entire displayed sequence. Each row keeps one sequence with the greatest coverage for that exact first task and start. Click a timeline row for the complete schedule. The timetable and detail rows show one way to complete the rest for each compatible event time.

## Reserve and confirm

**Reserve…** opens a separate review for shared work. It requires a complete schedule for every outcome. Only tasks that start before the decision get booked. Review new task names, exact times and reminders, then choose **Reserve in Planner**. Other possible schedules stay private. The event itself stays in Plan B, so keep its actual appointment in your calendar.

When the reserved work finishes, mark it complete in Tasks. Expand **I know the event time**, choose the confirmed time and review the remaining tasks. If the event time becomes certain early, this review can use the available time immediately. Acknowledge the choice and save once. Earlier reservations stay fixed. The app checks the current schedule again. An appointment added in another window can invalidate a proposal. Nothing is written on a failed check.

A Calendar period matching an event interval exactly may be that appointment. The review requires you to verify the match before proceeding. An ordinary task or another overlapping appointment blocks that event time. Calendar availability reflects the most recent desktop refresh. A later external change can still affect your day. Plan B never writes to Calendar.

**Release…** and the immediate Undo action affect only the most recent booking stage. Release restores linked tasks to their original day or inbox and removes unchanged tasks created by that stage. Undoing a confirmation keeps an earlier shared reservation. Releasing that earlier stage is a separate action. An elapsed start, edit or new reference can prevent release. In that case adjust the task in Planner. **Remove comparison** always leaves regular tasks and their times intact.

Choose **Copy for another day** to repeat the question. The new draft keeps estimates, time limits, exclusions and private draft names. Linked tasks become blank rows to fill in for the next day. The original bookings are untouched.

A week after a shared reservation, the saved list marks that comparison **Check in**. Opening it asks whether you started the shared work before knowing the event time. Answer or dismiss it. The response stays with the private comparison and triggers no notification.

## Dashboard and privacy

Glance opens the next unresolved decision. Standard lists first actions and how many possible event times each preserves. Wide adds a column per outcome when there is room. Choose a row to open that exact start and its completion schedules. **Saved comparisons** opens individual decisions or the full list. Tall and Large pair both views. The **Keep options open** layout includes Planner, Tasks and Forecast. Existing layouts stay as they are.

Turning off Plan B hides the page and widgets and preserves comparisons. Hiding a widget leaves the page available. Turning off Tasks or Planner suspends comparisons and bookings. No work is scheduled in the background.

Only [full workspace backups](Backups.md) preserve comparisons, task constraints, private drafts, alternate times booking receipts and check-ins. Keep those files private. Selective recovery and Workspace JSON omit these records. Retain a complete SQLite copy when moving your workspace. The selected Calendar overlay and event details stay out of comparison records. No Plan B command, MCP tool, model or Memory provider reads the alternatives. Approved tasks are ordinary Planner records, visible through normal task tools and exports.

## Implementation and checks

The search covers one civil day, one decision, up to three outcomes and one to six tasks. Times after midnight need a new comparison. Day boundaries use the local calendar. Starts, ends and events that would cross a skipped or repeated clock minute are excluded.

The solver enumerates every legal quarter-hour first start and the choice to wait. It builds exact chronological commitments before the decision. For a fixed order, placing the next task at its earliest legal start leaves at least as much room for later work. Since each possible event begins at or after the decision, that earlier placement cannot lose a previously compatible outcome. The solver uses this property after fixing the first start. It caches continuation searches by completed jobs, next available minute and possible outcomes. Separate branches may diverge only after the decision. The 75,000-state limit produces **Search incomplete** and disables approval.

Reviews keep task versions and busy intervals in memory. Approval checks the saved plan and linked task versions, work hours, local zone, current time and every proposed schedule again inside one SQLite transaction. The tests compare exact prefix coverage against exhaustive task assignments in 240 small cases and force a failure after task writes to check rollback. See `Tests/DaymarkCoreTests/PlanBSearchTests.swift` and `Tests/DaymarkCoreTests/PlanBServiceTests.swift`.

The privacy check in `Tests/CLI/PlanB.py` covers the CLI and both MCP revisions.

Run the following synthetic previews with the development toolchain active.

~~~sh
DAYMARK_PLAN_B_CHECKS=1 DAYMARK_PAGES=planB,planBRestricted,planBList,planBThree,planBReserved,planBConfirmed scripts/preview.sh plan-b 1220 832
DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal DAYMARK_LONG=1 DAYMARK_PAGES=planB,planBRestricted,planBThree scripts/preview.sh plan-b-dark 1110 770
DAYMARK_LONG=1 DAYMARK_PAGES=planB,planBList,planBThree scripts/preview.sh plan-b-small 620 620
DAYMARK_EMPTY=1 DAYMARK_PAGES=planB scripts/preview.sh plan-b-empty 620 620
~~~
