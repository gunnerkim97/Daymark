# Working hours

In **Planner**, click the clock with a checkmark, or open **Plan… → Working hours**. The weekly schedule is optional. If you prefer the same start and end each day, leave it off and adjust **Hours** in the plan sheet.

## Set a week

1. Turn on **Use weekly hours**. Select a weekday, check **Workday** and enter its start and end. Midnight as an end time means the end of that day. For a day off, clear **Workday**.
2. Choose **Add break** to protect time. Change the proposed name and times as needed. Breaks must stay within the workday and cannot overlap. There is room for eight per day.
3. **Copy hours** copies that weekday’s settings, including breaks and workday status, to Monday through Friday or to all seven days. The sheet offers Undo for that copy. Review the per-day totals along the top.
4. Select **Exceptions** for a single date. Choose **Take day off** for a holiday or **Set different hours** for a special schedule. Use **Saved dates** to revisit an exception and **Use regular hours** to remove it.
5. Choose **Save hours** or press Return. Cancel discards the draft. Switching off weekly hours and saving pauses the rules while keeping them available for later.

A new weekly schedule starts with Monday through Friday active and the current simple hours. Exception dates replace the usual hours for that entire day. Weekday buttons follow the Mac’s first day of the week. Existing task times remain unchanged.

## Find room for work

The numbers in **Planner** have different scopes.

| Figure | What it counts |
| --- | --- |
| Booked | Time covered by a task block or a selected busy calendar event, inside or outside working hours. Overlapping minutes count once. |
| Open | Future work minutes left after subtracting breaks, fixed blocks, selected busy events and the chosen gap around blocks. The calculation excludes the current minute once it has begun. |
| Longest opening | The longest uninterrupted stretch of open minutes before placing suggestions. Automatic starts round up to a quarter hour, so a task with that exact duration may still need a different slot. |

Click the week’s open time to jump to a day, then click the day’s open time to pick a free interval. The day view shades reserved breaks in amber. An empty day on the Schedule widget can offer a 30-minute block when one fits. In the plan sheet, a full day offers the next working date within 31 days when available. The shortcut changes the date being previewed. It leaves dated tasks in place.

**Find opening** and automatic plans respect protected hours. A task requiring two hours will pass over two separate one-hour openings. Explicit task moves can override a warning. Applying a suggested placement rechecks the clock, current tasks and saved hours. The desktop also checks selected [Apple calendars](Calendar.md). If the source changed in a way that affects the chosen times, refresh the proposal.

Times follow the local clock. A spring clock jump removes the missing minutes from capacity. During an autumn clock change, an hour appears once and its first occurrence determines availability. A break keeps its local times when you travel.

## Tools and storage

The CLI and MCP read the saved weekly schedule from the workspace. Run these commands with your local executable, using the [CLI guide](CLI.md) for setup.

~~~sh
"$DM" plan capacity --day tomorrow --days 7 --gap 10
"$DM" plan preview --day tomorrow --days 3 --gap 10
~~~

The output includes opening intervals in local minutes from midnight. A start of 780 means 13:00. Slot ends are exclusive. When the weekly schedule is active, omit explicit start and end flags. If you use the simple schedule, the CLI defaults to 09:00–17:00 and accepts overrides. The gap for a CLI request defaults to zero. For a plan involving Apple calendar events, use the desktop. The tools never receive those events.

One saved rule set lives in the local SQLite workspace. A full workspace backup preserves it. [Portable imports](Portability.md) transfer authored content and leave schedule preferences on the destination untouched. Removing a break or exception only changes future scheduling suggestions. Simple hours and the last desktop gap are app preferences on this Mac.
