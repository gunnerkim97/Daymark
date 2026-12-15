# Daymark for iPhone and iPad

Daymark starts on **Today**. You can add a task, give it a time, link a field note, check off a habit and write about the day while offline. A new installation opens an empty local workspace. The illustrations here show disposable examples in the native iOS 27.3 simulator.

[Build the app](#build-the-app) · [Pair devices](#pair-devices) · [Run the checks](Tests.md) · [See the Mac workspace](../DAYMARK.md)

![iPhone dashboard with the day button, task list and Focus timer marked](../docs/images/mobile/phone-dashboard.svg)

## Build the app

Use **iOS 17 or later** or **iPadOS 17 or later**. Build with full Xcode 16 or newer and the iOS SDK on a Mac. The project uses synchronized source folders. The verified setup used Xcode 27.3 on Apple silicon.

1. Keep the entire checkout together. Open [Daymark.xcodeproj](Daymark.xcodeproj), select **Daymark** and pick an iPhone or iPad simulator. A matching simulator runtime must be installed.
2. Press **⌘R**. Ordinary launches use the device’s own database. For a disposable example, use [the Debug preview](Tests.md#inspect-a-preview-page).
3. For a physical device, select the Daymark target under **Signing & Capabilities**. Pick your development team and an available identifier. Choose the connected device as the run destination and build. Use the same mobile identifier across your phone and tablet. Keep personal signing changes out of public commits.

There is no mobile account service. You need a development signing setup for physical installation. A simulator build cannot be installed on an iPhone. The source package includes no certificate, provisioning profile or App Store build.

## Customize Today

Hold a card, or tap the sliders. Drag a card above its controls to place it in another cell. The grid swaps overlapping cards when possible. The arrow menu also moves it one step at a time. A quick swipe scrolls. For longer moves, scroll and repeat or use the directional menu. Choose a standard or double-width card, hide it with the minus control, or bring it back under **Widgets**. **Undo** restores the preceding arrangement. **Auto-fit** closes gaps at this column count.

![Arrange mode on iPhone with controls for choosing, moving and resizing widgets](../docs/images/mobile/phone-arrange.svg)

On iPad the sidebar stays beside your work when space permits. Narrow windows use the same tabs as iPhone. Positions are saved separately at each column count. Widget widths and visibility apply across layouts on the same device. Settings offers **Choose widgets → Restore default layout**. These widgets live inside Daymark.

![iPad dashboard with marked navigation, widgets and sync status](../docs/images/mobile/pad-dashboard.svg)

## Plan and finish work

In **Tasks**, choose Open, Today, Inbox or Done. Tap the title to edit details, a checklist, tags, timing or prerequisites. Use the circle to complete or reopen an item. A dependency loop detected after merging shows the affected records. Review them and remove the incorrect prerequisite.

![Task filters, aligned status fields and the completion control](../docs/images/mobile/phone-tasks.svg)

**Planner** separates fixed times from tasks that can fit anywhere in the day. A plan date reserves a day. A deadline records when the work is due. Opening a scheduled task lets you change the block. In **Projects**, review the tasks and milestones associated with one project. Saved reminder offsets travel with tasks. The current mobile app has no reminder editor or notification scheduler.

![Week selection, time blocks and flexible work in Planner](../docs/images/mobile/phone-planner.svg)

## Search and follow links

Tap the search field on **Today**, the magnifying glass in the iPad sidebar or **⌘K** on a connected keyboard. **⌘N** opens a new task. Search task, project and note content or a #tag. A result in **Connected records** has a saved relationship to a match. Read the reason before opening it. Try searching the example notes for `lens` and selecting **Tasks**.

![Two direct results and an indirectly connected project](../docs/images/mobile/phone-search.svg)

Tap the connection count to open the map. Open the centered record or choose a neighbor to follow it. Search and the map use locally available tasks, notes, projects and their links, including unambiguous written references like `[[Opening spread]]`. Search excludes diary entries. Tags **#private**, **#no-memory** and **#비공개** keep a task or note out of global search and Connections. They do not prevent sharing if the category is enabled. Mac Memory permissions, vectors, evidence receipts and model access stay on Mac. See [Mac graph search](../docs/Mac.md#search-from-any-app) for the broader index.

![A project and four neighboring tasks on the iPad map](../docs/images/mobile/pad-map.svg)

## Reflect and keep momentum

- **Notes** supports plain and Markdown text, tags, linked tasks, note references and reading. Structured meeting notes, digests and decisions open read-only to preserve Mac-specific history. If an edit goes stale, keep a separate copy before leaving the editor.
- **Diary** offers local writing ideas from completed tasks, upcoming plans and earlier entries. Review the selected moments, then choose what to add. Unpublished drafts stay on this device. The Mac offers the separately approved [model-assisted writing flow](../docs/Diary.md).
- **Focus** runs a local timer, optionally for a task. Focus history stays on this device. Habit totals based on local sessions can therefore differ across devices.
- **Habits** shows the last week and lets you update manual counts. The app derives task-based totals from the tasks available here.

![Dark appearance with a weekly habit summary and daily check-ins](../docs/images/mobile/phone-dark-habits.svg)

## Pair devices

Use **More → Sync devices** on the phone, **Sync devices** in the tablet sidebar or **Settings → This Mac → Sync devices…** on Mac. Allow local network access. Create one group on a trusted device. Transfer the invitation privately and join that group on the others. Confirm the short group ID and inspect the shared categories on each device. Anyone with a copy of the invitation can join.

![Sync screen showing the connection state, category switches and group creation](../docs/images/mobile/phone-sync.svg)

Keep Daymark open on the same local network. The app exchanges saved changes automatically. Mobile sync pauses in the background and catches up on return. Only categories selected at both ends travel. When sharing tasks without projects, leave **Unavailable project** selected to keep a task’s project link. Read [Sync devices](../docs/DeviceSync.md) before pairing, especially the sections on existing data, deletions and conflicting edits.

## Verification

Run `make check-mobile` with full Xcode for the unsigned device build, simulator app and test bundle. Run `make check-sync` for the isolated sync suite. See [Tests.md](Tests.md) for the installed-app checks, UI tests, three-process transport test and the exact scope of each result.

The three-process trial exchanged task, note and habit changes between a Mac helper and two simulator apps, including a period without the Mac. It used authenticated encrypted TCP over localhost. In [four timed runs](../docs/DeviceSync.md#measured-delivery-time) both simulator apps confirmed all 120 saves, with a median of 293.5 ms to confirmation from both databases. Actual Bonjour discovery, Keychain pairing, Wi-Fi changes, physical device performance and signing require separate device tests.

[Shared model list](Core.sources) · [Project generator](../scripts/mobile/project.py) · [Annotated captures](../scripts/tour/mobile.py) · [Development handoff](../docs/Development.md)
