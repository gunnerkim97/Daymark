# Days together

Find several consecutive days off for two to six people. Open **Days together** under **Projects & people**, or use the sun button in [Planner](Planner.md) to start from the displayed day. You can begin with an empty workspace. No sign-in, contact list or calendar connection is required.

## Try six days

Choose **Try six days**. The editable example starts on the next Thursday. Each person can take one day of leave.

| Person | Thu | Fri | Sat | Sun | Mon | Tue | Limit |
| --- | --- | --- | --- | --- | --- | --- | ---: |
| You | Free | Work | Free | Free | Work | Free | 1 |
| Partner | Work | Free | Free | Free | Free | Work | 1 |

Choose a start in the date row. Thursday through Sunday and Saturday through Tuesday both cost one day each. Friday through Monday would cost two of yours. Mark Friday **Busy** on your row. Saturday becomes the only fit.

**Cancel** discards the exercise. **Save plan** keeps your calendar and checks your own Planner work. The exercise creates no sample tasks. If you already have a Friday installation, mark Friday as Work and lock the installation in **Work** instead.

## Make a plan

- **Dates** sets the first day, a window of up to 31 days and a break of up to 14 consecutive days. A start must fit inside the window. Dates stay on the same local calendar day when you travel.
- **People** sets a weekly pattern and a leave allowance in whole days for each person. The initial manual pattern assumes Monday through Friday. Additional people start with unknown days. Your own row can follow [Planner working hours](WorkHours.md), including its dated exceptions. If those hours become unavailable, dates without an override become unknown.
- **Calendar** adds dated overrides. Work costs one day of leave. Free costs none. Busy means the day is protected. Unknown leaves the answer open. A dot marks a dated override. A date keeps its override when the window moves. Use **Clear overrides** for that person to return to their weekly pattern.

Click a cell to cycle or use its contextual menu. With a cell focused, use the arrows to move, **F** for Free, **W** for Work, **B** for Busy and **U** for Unknown. **R** restores the usual pattern on that date. Choose a start in the date row or drag across the calendar. On a saved board, changes to cells and leave limits save immediately and offer Undo.

## Compare two breaks

**Options** checks every consecutive span. Leave is the total across people. **?** means the amount is unknown. **≥** shows the minimum when some dates still need an answer. The right edge of each calendar row compares one person’s required leave with their limit. **Work** shows the estimate for entire open tasks even when only the end of an overnight block touches the break. An overnight task counts once in the total. Due counts open deadlines during the break.

Pin up to two starts. Open **Compare** to see costs for each person, fixed blocks, deadlines and how much work has only a late opening in the search. A star records a tentative first choice. Pins keep their dates and refresh their costs as schedules change. Unpin affected dates before changing the break length or moving them outside the search.

The dashboard’s **Days together** view opens a candidate and its work review. **Pinned breaks** opens the most recently edited plan with pins. Its Wide view compares leave per person and work estimates. On an empty dashboard its companion opens **Try six days** directly. Both support Glance, Standard, Wide, Tall and Large. Try the **Time away** dashboard layout.

## Review displaced work

A pin never makes a reservation. **Work** shows what would have to move. Use a lock to keep an installation or another commitment fixed in this plan. Calendar blocks appear as Busy. Private tasks stay protected. A running or paused Focus session, a booked Dispatch block, a task on hold, an archived project, a repeating task, a divided task or a block that has started can prevent a move.

Daymark tries seven days on either side of the selected break. An opening must be on one of your own working days and inside Planner hours. The search respects breaks, gap preferences, dependencies, quarter-hour starts and inclusive deadlines. It uses the existing [Planner](Planner.md) rules for clock changes. The second pass tries earlier openings if the nearest choices leave work unscheduled. A different order or a wider search might still work. A late opening is a warning and can never be applied.

Only selected, readable Calendar sources participate. **Daymark only** means no external calendars are being checked. Missing calendar coverage prevents applying moves. Turning off Tasks or Planner leaves the manual calendars available and stops work checks.

**Review moves…** opens the complete proposal. **Move tasks** rechecks each change against the current workspace and calendar. Nothing moves if a schedule changed, a deadline would be missed or any move remains unresolved. The Undo notice restores the group only while the relevant schedules and task versions still match. With active weekly hours, choose **Review days off…** after clearing future dates. This second confirmation shows each of your working dates and whether it came from the week or a dated override. **Mark off** adds dated Planner exceptions and preserves hours and breaks. A row that follows Planner counts these as free unless manually overridden. **Undo** restores the previous profile while the schedule still matches. **Planner hours…** opens the existing editor for individual changes. Daymark never writes to someone else’s schedule, submits leave or edits calendar events.

## Privacy, backup and removal

Participant names, calendars and allowances stay in the local workspace. They do not enter Memory, portable JSON or CSV. Full SQLite backups include them. Restore a complete workspace from a full backup to recover these plans. Selective content recovery excludes them. Protect existing backup files separately.

Each plan starts private. **Include this plan in CLI and MCP totals** permits `daymarkctl days status` and the read-only MCP tool `daymark_days_status` to return only the number of shared plans, pins and first choices. Removing the check takes effect when you save. A private workspace and an empty workspace both return zeroes. Disabling the module hides both widgets and the Planner entry point, blocks this tool and preserves plans.

Open **All plans** to remove one plan with its trash button. The **Manage plans** menu offers **Remove all plans…**. Confirm to clear participant data, budgets, overrides, pins, protected task links and sharing choices. Undo is available briefly while the workspace still matches. Tasks, calendar events, Planner hours and backup files stay unchanged.
