# Copy from Apple Reminders

Move selected pending reminders into Daymark as tasks. The originals stay in Reminders. You can change or complete a copy in Daymark without affecting the original.

## Choose what to bring over

1. In the packaged Mac app, open **File → Copy from Reminders…**. You can also open the project menu in **Tasks** or search for **Copy from Reminders** with **⌘K**.
2. Click **Show lists…**. The first time, macOS asks for full access to Reminders. Daymark reads the names of available lists and accounts. Select a list to see its pending reminders.
3. Choose a Daymark project, or use **No project**. When Projects is off, copies have no project. Under **Use due dates as**, choose how to handle dates.
4. Select individual titles or use **Select new**. The **Selected** view shows everything that will be copied, including choices hidden by a search.
5. Choose **Copy** or press **⌘Return**. Daymark checks the selected list and the workspace again before saving the whole group. If anything selected has changed, refresh the preview. An unchanged choice stays selected.
6. Check the new tasks. Use **Undo copy** or **⌘Z** while this summary is open to remove all the new tasks. If a task has since changed or gained a link, Daymark keeps the group intact. Click a row to open the corresponding task, or choose **Done** to return to your previous view.

![A native review of pending reminders, with two selected tasks and a same-title warning](images/reminders.png)

## Dates and details

| Choice | What the task gets |
| --- | --- |
| Deadline | A whole-day deadline. The task remains in the Inbox until you plan a day. |
| Planned day | A day in Planner. You can reserve time for the task there. |
| No date | An unscheduled task in the Inbox. |

A reminder with no due date stays unscheduled in every mode. Date-only and floating reminders keep the displayed day. A reminder with both a time and a time zone uses the corresponding local day on this Mac. Check the date before copying if you are travelling. Daymark marks unreadable dates for individual review and leaves those tasks unscheduled.

A copy keeps the literal title and priority and starts with Daymark’s usual 30-minute estimate. Shortcuts such as **tomorrow** or **#print** stay in the title. Times, alerts, notes, locations, attachments and repeat rules stay in Reminders. A repeating reminder makes one ordinary task. The copy and original are independent, so finishing a task in one app leaves the other unchanged.

## Preventing duplicates

- **Already copied** marks an existing task for the same local reminder, even after editing, moving or completing it. A second copy is blocked while that task exists. If a recurring reminder keeps its identifier, its next occurrence is covered by this check too.
- **Same title in Tasks** includes both open and completed tasks, across projects. **Same title in list** identifies reminders with matching titles in the chosen list. Capitalization, repeated spaces and character width differences are ignored. Choose **Compare** to inspect existing Daymark tasks. Select a warning individually if it really represents separate work.
- **Select new** includes visible, eligible reminders without warnings, up to 200 per copy. Check additional items in another pass. One list can contain up to 10,000 pending reminders. **Clear all** clears choices in every filter.
- Blank or oversized titles must be edited in Reminders first. A title can contain up to 8,192 characters within 32 KB.
- Apple can replace a [local reminder identifier](https://developer.apple.com/documentation/eventkit/ekcalendaritem/calendaritemidentifier) after a full sync. Another Mac can also use a different identifier. Review the same-title warnings carefully after a move or re-sync. A change to both identifier and title can escape detection.

## What stays private

Opening the sheet does not request permission. The app asks only after you choose to see lists. Apple’s [EventKit access model](https://developer.apple.com/documentation/eventkit/accessing-the-event-store) requires full Reminders access for reading. Daymark makes no edits to the source and performs no background imports. Revoke permission at **System Settings → Privacy & Security → Reminders**. Existing Daymark tasks remain until you remove them.

List and account names, unselected reminder content and original identifiers are excluded from workspace storage. The task UUID is derived from the local reminder identifier with a one-way hash to catch repeated copies. Saved tasks are visible wherever normal Daymark tasks are available, including search, [CLI and MCP](CLI.md), task context shared with an agent, [backups](Backups.md) and [exports](Portability.md). Agent tools cannot request or query Apple Reminders. Disable Tasks to hide the entry points.

## Implementation notes

The macOS 14 app declares the [Reminders purpose string](https://developer.apple.com/documentation/bundleresources/information-property-list/nsremindersfullaccessusagedescription) and uses the [full-access request](https://developer.apple.com/documentation/technotes/tn3153-adopting-api-changes-for-eventkit-in-ios-macos-and-watchos). Its [pending-reminders query](https://developer.apple.com/documentation/eventkit/ekeventstore/predicateforincompletereminders%28withduedatestarting%3Aending%3Acalendars%3A%29) supplies one selected calendar and no date bounds. The reader extracts value snapshots for review and rechecks the same list before a write. Daymark cannot lock the external store while committing its local transaction. The [due-date interpretation](https://developer.apple.com/documentation/eventkit/ekreminder/duedatecomponents) and [three priority levels](https://www.rfc-editor.org/rfc/rfc5545#section-3.8.1.9) follow EventKit and iCalendar semantics.

Native tests use an isolated fixture reader and temporary workspaces. They never request macOS permission. Live permission prompts and provider-specific behavior require a separate opt-in check in a packaged app.
