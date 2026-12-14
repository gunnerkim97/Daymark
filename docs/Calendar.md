# Calendar and time blocking

Daymark works with no calendar account. The app can reserve time from selected Apple calendars or save a portable copy of planned tasks. These controls are in **Settings → Calendar** and under the calendar icon in Planner.

## See busy time

1. In the packaged app, choose **Connect**. macOS asks for full access because [EventKit requires this permission to read events](https://developer.apple.com/documentation/technotes/tn3152-migrating-to-the-latest-calendar-access-levels).
2. Select the calendars that should affect your schedule. The initial selection is empty. The app reads events only for selected calendars.
3. By default, blocks show **Busy**. Enable **Show event titles in Planner** to see names. **Reserve busy all-day events** is optional. Free, canceled and declined invitations are skipped. A calendar that supplies no availability information is treated as busy.
4. In Planner, use **Plan** or **Find opening**. Busy intervals reduce open time alongside existing task blocks. Daymark marks overlaps and lets you inspect an event. Edit the original in Calendar.

Choose **Start meeting note** in event details to open [a new meeting](Meetings.md) with the selected date. Add the title, participants and decisions yourself.

Daymark never writes to the event store. Selected calendar IDs and display options stay in the app’s preferences on this Mac. Calendar labels, titles and event times stay in memory. They are excluded from Daymark’s database, backup, search, model prompts, CLI, MCP and task export. The CLI and agent tools plan against Daymark tasks alone. Use the desktop preview when Apple availability matters.

**Disconnect** clears the selection, cached values and display settings. To revoke the system permission itself, open **System Settings → Privacy & Security → Calendars**. If a calendar disappears, review the selection and choose **Forget unavailable calendars**. Planner pauses automatic scheduling while selected calendars are unavailable or refreshing.

## Export a schedule

Choose a date range in **Export tasks** and select **Export .ics**. This works without granting access to Apple Calendar. Only tasks with a planned date are eligible. Completed tasks and note text each require an explicit choice. The file contains task titles and times, so keep it private if needed.

[Import the file in Calendar](https://support.apple.com/guide/calendar/icl1023/mac) using **File → Import**. A separate calendar makes the exported snapshot easier to remove and keeps it out of the availability overlay. Importing a file does not enable sync. Future occurrences of recurring tasks appear in later exports once Daymark has created them.

## For maintainers

- EventKit’s [synchronous event query](https://developer.apple.com/documentation/eventkit/ekeventstore/events(matching:)) runs on an isolated actor. It uses a bounded range around the current month and up to two recently requested months. Refresh follows [Apple’s store change notifications](https://developer.apple.com/documentation/eventkit/updating-with-notifications), activation and day or time-zone changes. Pending results are discarded if a newer request supersedes them.
- The desktop-only availability projection splits overnight events at local midnight and rounds partial minutes outwards. The repeated autumn clock hour has a single display lane, so the projection conservatively reserves the affected civil range. Read-only IDs identify the projection even if the cache changes while a menu is open.
- [RFC 5545](https://www.rfc-editor.org/rfc/rfc5545) guides the exported events. Timed events use UTC. Untimed tasks use a local date, an exclusive end date and transparent availability. Output uses escaped text, stable task IDs, CRLF endings and folded UTF-8 lines of at most 75 bytes.
- The package targets macOS 14 or later and declares [NSCalendarsFullAccessUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nscalendarsfullaccessusagedescription). A sandboxed distribution must also use Apple’s [calendar entitlement](https://developer.apple.com/documentation/eventkit/accessing-the-event-store).
- The automated fixtures use synthetic calendar intervals and local task records. Live permission prompts, provider-specific availability and importing into a real account require a separate opt-in integration pass.
