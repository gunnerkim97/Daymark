# Dispatch

Plan a short outing from one departure point to as many as six stops. Give each place its opening hours, enter travel estimates you trust and compare return times. Dispatch uses wall-clock minutes on the selected local day. It never requests your location or looks up directions.

## Plan a delivery

Choose **Dispatch** in **Projects & people**, then **New trip**. Enter the trip name, day and starting place, choose when to leave and set **Finish by** if needed. Clear **Return to the start** to finish somewhere else.

A simple example starts at a studio at 09:00 and must finish by 10:35. Set a 10-minute default on **Travel times**.

| Stop | Visit | Required order | Optional |
| --- | ---: | --- | --- |
| Print shop | 20 min | Any | No |
| Editor | 20 min | After Print shop | No |
| Art supplies | 15 min | Any | Yes |

The full outing lasts 95 minutes. **Earlier return** drops the extra stop and gets back by 10:10. Choose **Try delay** and add 20 minutes to the print shop visit. The shorter trip now returns at 10:30. A delay of 26 minutes means even the two required stops miss the deadline. **Reset** returns to the saved plan. These comparisons leave the trip and its reservations untouched.

- **Stops** lets you set an opening window and add a closure. A 20-minute visit arriving at 11:41 cannot use a window ending at noon. If a second window opens at 13:00, the 79-minute wait counts toward the total waiting limit.
- **Only after** requires a previous stop. A required delivery that depends on an optional pickup always keeps that pickup. A fixed appointment can use a window exactly as long as the service, for example 11:00–11:30 for a 30-minute appointment.
- **Choose task** links an open, flexible task for the selected day or an undated task. Tasks with a time, on hold, repeating or already assigned to a different stop stay out of the list. The task supplies the service duration. Task prerequisites on the trip also set visit order. Schedule or complete other prerequisites first.
- **Travel times** lets you override a leg in one direction. Select each starting point to set estimates to the other stops and the return destination. Use zero for a leg you can complete without travel. Without a default, the solver skips routes with missing legs and reports that limitation.

## Read the itinerary

Dispatch tries the most stops first. Among routes with the same coverage it prefers the earliest finish, then less travel, then fewer default estimates. Input order resolves any remaining tie. **Other order** shows the second route at the same coverage. **Earlier return** takes the fastest route that leaves out at least one additional optional stop and finishes sooner.

When no route meets your deadline, Dispatch can offer a later finish. It includes the last leg and still honors appointments, closures, working hours and breaks. **Review** opens the proposed deadline in the editor. The original stays unchanged until you save. You still review the itinerary separately before reserving any time.

The colored bar shows elapsed travel, waiting and visit time. Select a segment or a stop row to inspect its place, opening times, exact service interval, travel estimate and any linked task. The final segment opens the last stop. Each line has a keyboard-accessible button. The minutes shown as early compare your return with your chosen deadline. A shop can still close sooner than that margin suggests.

The outing reserves one continuous interval. A new meeting inside a wait is a conflict. Existing time blocks and any selected Apple calendars must leave the entire outing clear. Working hours and protected breaks apply when a weekly schedule is active, unless you turn them off for this trip. If selected calendars are refreshing, booking waits until the desktop has the current view. See [Calendar](Calendar.md) for the optional connection and its limitations.

## Reserve or release

A draft does not change Planner. Choose **Review booking** to see exactly what will change. Linked tasks keep their estimates and reminders and gain a start time. Remaining adjacent travel, waiting and unlinked service minutes become a regular **Time away** task tagged **dispatch**. This can produce multiple tasks around the linked visits. They count as ordinary tasks throughout Daymark, including in task exports and workload totals. Each minute is reserved once. Calendar event titles and trip place names stay out of generated tasks. Dispatch never writes to Apple Calendar.

After **Reserve trip**, choose **Mark visited** to advance the next stop. This records the visit only. Complete the linked task separately in Tasks. **Undo last visit** moves back one step. A delay preview holds visited stops fixed and ignores the trip's own reserved blocks while checking for new commitments. Reset before advancing the real itinerary.

**Release reservation** restores the dates of the original flexible tasks and removes the Time away tasks. It requires unchanged tasks and no visited stops. It also refuses to break a new link. If you edited one of the reservations, adjust it yourself in Planner. **Delete trip** removes only the saved trip, visits, sharing preference and reservation links. It leaves scheduled tasks alone.

For another run, choose **Plan another day** from the trip menu. Confirm the new date and check opening hours before saving. The draft keeps the stops, service estimates, explicit order, time limits and travel times. It gets fresh IDs. Reconnect any flexible tasks that apply to this run. Task dependencies, reservations, visits and tool access stay with the original.

## Dashboard and visibility

- **Dispatch** opens the next reserved visit. It shows the departure, arrival and visit times. A changed block or a newly visible conflict prompts a Planner check. The return time opens the complete itinerary. When there is no upcoming reservation, you can open a saved draft.
- **Trips** opens one of the next three saved plans or the searchable list. The saved count includes past trips.
- Both views support Glance, Standard and Wide. Tall and Large pair both views on one card. The **On the go** starting layout combines them with Planner, Tasks and the morning briefing. Existing boards remain unchanged.

Turning Dispatch off in Settings hides its page, widgets and tool access while preserving plans. Planner tasks already reserved remain scheduled. A draft without linked tasks can be explored with Tasks or Planner off, but the app cannot verify availability or make a booking in that state.

## Privacy, recovery and tool access

Trip settings, estimates, stop names, approvals and check-ins are local records. Only [full workspace backups](Backups.md) preserve them. Content exports omit the trip records because they include local place names, task links and version-bound reservations. Any scheduled tasks are ordinary exported tasks if you include Tasks. Keep full backups private.

The **Include in tool counts** switch starts off for each trip. It lets read-only command-line and MCP clients see totals for the trips you choose, saved reservations and remaining visits on those reservations. The output has three integers. It contains no addresses, names, IDs, dates or calendar records.

~~~sh
daymarkctl dispatch status
daymarkctl mcp --tools daymark_dispatch_status --list-tools
~~~

## Implementation and limits

The pure Swift solver searches a maximum of six stops. A complete six-stop tour has 720 possible orders. Its search tree has at most 1,956 nonempty prefixes, including shorter routes. It checks predecessor masks at each step, tries the earliest complete opening window and evaluates the final leg separately. It tracks the earliest late finish in the same pass and excludes late routes from all booking options. A valid short return does not end the search for additional stops. Static travel estimates and a fixed departure make earliest service sufficient for each order. Miss messages describe individual attempts and are not a proof that changing just one constraint will repair the plan.

This version uses one day and one local time zone. It rejects travel through a skipped or repeated clock minute. An outing away from the time change on the same day can still be reserved. Midnight at the end of the day is exclusive. It does not model traffic, multiple travelers, overnight routes, partial attendance or changing travel times by time of day.

The booking review compares the current trip and task row versions, work schedule, calendar availability, current local time and selected route in a transaction before writing. A competing task update followed by a revert still changes its row version. Calendar data stays in the desktop process. External events can change again after the last refresh. The app reports new overlaps it sees on a saved itinerary.

The focused tests are in `Tests/DaymarkCoreTests/DispatchPlan*Tests.swift` and `Tests/CLI/DispatchPlan.py`. Run the hidden native checks in a synthetic workspace.

~~~sh
DAYMARK_DISPATCH_CHECKS=1 DAYMARK_PAGES=dispatch,dispatchReserved,dispatchVisit scripts/preview.sh dispatch-checks 1220 832
DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal DAYMARK_LONG=1 DAYMARK_PAGES=dispatch,dispatchMiss,dispatchCards scripts/preview.sh dispatch-compact 610 555
~~~
