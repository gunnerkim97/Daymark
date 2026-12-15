# Daymark for iPhone and iPad

Daymark starts on **Today**. You can add a task, give it a time, link a field note, check off a habit and write about the day while offline. A new installation opens an empty local workspace. The illustrations here show disposable examples in the native iOS 27.3 simulator.

| Get started | Plan work | Explore |
| --- | --- | --- |
| [Build the app](#build-the-app) | [Quick add](#quick-add) | [Search and follow links](#search-and-follow-links) |
| [Customize Today](#customize-today) | [Choose between two](#choose-between-two) | [Search by meaning](#search-by-meaning) |
| [Pair devices](#pair-devices) | [Find time](#find-time) | [Notes, Diary, Focus and Habits](#reflect-and-keep-momentum) |
| [Run the checks](Tests.md) | [Task alerts](#task-alerts) | [See the Mac workspace](../DAYMARK.md) |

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

### Quick add

Tap the lightning bolt on **Today** or in **Tasks**, or press **⇧⌘N**. Try either of these lines. Both plan 45 minutes tomorrow starting at 15:00.

| Language | Type one line |
| --- | --- |
| English | `Review proofs tomorrow at 3pm 45m #print` |
| Korean | `교정본 검토 내일 오후 3시 45m #인쇄` |

Use spaces between shortcuts. In Korean, `오후 3시 45분` means 15:45. Use `45m` after the start time for a duration. **Shortcut guide** also covers deadlines, repeats, projects and priority.

If you typed `dkssud` with the English keyboard active, expand **Wrong keyboard?** and tap **Use 안녕** to change the draft. **Undo keyboard change** restores the previous text until you edit it again. **Keep original text** treats the line as a title when you want to keep words like “tomorrow”.

Check the preview, including the destination and any overlap warning. From **Today**, a task with no date or deadline defaults to today. A new project such as `+Studio` needs your approval under **Create project**. Only **Add task** or **⌘Return** saves the draft.

![Quick add shows the Korean task title and schedule before saving](../docs/images/mobile/phone-quick-add.svg)

### Choose between two

Open **Tasks → Shortlist** using the split rectangle. Choose 2–16 open tasks whose prerequisites are complete. Set **Places on shortlist** and tap **Compare**. If all the tasks fit, tap **Review** instead.

Choose the task you would finish first in each pair. You can skip a pair and return to it later. With a keyboard, press **1** or **2** to choose, **S** to skip or revisit skipped pairs, and **⌘Z** to undo. Daymark stops when the answers settle which tasks fit. [The rank ranges](../docs/TaskShortlist.md#read-the-ranks) show why.

Check the total estimate, then tap a confirmed task to open its editor. Comparisons leave dates and priorities unchanged. Closing the sheet discards your choices. If a task changes or a prerequisite reopens during comparison, review the latest tasks and start again.

![Two tasks side by side in the iPad Shortlist comparison](../docs/images/mobile/pad-shortlist.svg)

### Find time

**Planner** separates scheduled blocks from flexible work. A plan date reserves a day. A deadline records when the work is due. In **Projects**, review tasks and milestones for one project.

![Week selection, time blocks and flexible work in Planner](../docs/images/mobile/phone-planner.svg)

1. Choose a day in **Planner** and tap **Find time** or press **⇧⌘F**. Tap the task to pick flexible work for that day or an untimed Inbox task. Tasks on hold and tasks in archived projects stay out of this list.
2. Set **Hours** and **Gap between tasks**. The search checks Daymark blocks on this device, including overnight work, along with prerequisites, deadlines and repeat limits. Mac work hours and external calendars are separate.
3. Tap an opening. In **Review time**, use the slider or stepper to adjust the start if there is room. **Schedule task** or **⌘S** checks the opening again before saving just the day and start time. If another device filled the gap and that edit has arrived, choose a new opening.

![Planner offers times for an open task on iPhone](../docs/images/mobile/phone-find-time.svg)

### Task alerts

In a task, set a day and start time, choose **Remind** and save. A 14:00 start with **15 min before** gives a 13:45 reminder. The offset travels with the task when Tasks sync is on.

On each device where you want notifications, choose **Settings → Task alerts → Enable task alerts** and allow notifications. The phone’s Settings page is under **More**. Alerts use generic text and can appear on every enabled device. An offline phone can still alert until it receives a schedule change. See [Task alerts](Alerts.md) for the queue limit, opening a reminder and silencing one device.

## Search and follow links

Tap the search field on **Today**, the magnifying glass in the iPad sidebar or **⌘K** on a connected keyboard. **⌘N** opens a new task. Search task, project and note content or a #tag. In the [preview](Tests.md#inspect-a-preview-page), search for `lens`. **Matches** shows the note *North bank walk*. Choose **Tasks** to find *Walk the north bank* under **Connected records** through its saved link to that note.

If a search finds no text matches or connected records, Daymark can suggest switching the query between English and Korean keyboard layouts. **Search for…** appears only when the suggested query finds a result. Tap it to change the search.

![Two direct results and an indirectly connected project](../docs/images/mobile/phone-search.svg)

Tap the connection count to open the map. Open the centered record or choose a neighbor to follow it. Search and the map use locally available tasks, notes, projects and their links, including unambiguous written references like `[[Opening spread]]`.

![A project and four neighboring tasks on the iPad map](../docs/images/mobile/pad-map.svg)

### Search by meaning

1. In **Today**, tap **Search tasks, notes and links** or press **⌘K** with a keyboard. On iPad you can also use the sidebar magnifying glass.
2. Select **Tasks**, turn on **Meaning** and describe the task in English or Korean. Use the same language as the task. Each new search session starts with Meaning off.
3. Check **Matches** and **Connected records** first. **Similar by meaning** adds up to four other suggestions. Tap one to verify the original.

Daymark checks up to 40 recent records in the selected filter before matching languages. It orders tasks by completion date, or creation date for open tasks. An installed Apple model compares the start of each task’s title and notes. For older tasks, checklist steps, tags or words later in the notes, try text search.

Text and links still work without the model. After 40 searches, switch **Meaning** off and on to start a fresh session.

**Search privacy** applies to every result group. Diary entries stay out of global search. Tags **#private**, **#no-memory** and **#비공개** exclude tasks and notes from global search and Connections. Those records can still sync when their category is enabled. Meaning works on this device without model downloads. It keeps the index in memory for the session and saves no query history. [Mac graph search](../docs/Mac.md#search-from-any-app) uses its own index and Memory permissions.

![Search for lens finds the note and its linked task while the Apple model is unavailable](../docs/images/mobile/phone-meaning.svg)

See the [English and Korean study](../docs/audits/mobile-meaning.md) for an offline test of these rankings on a Mac with Apple language assets.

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

The three-process trial exchanged task, note and habit changes between a Mac helper and two simulator apps, including a period without the Mac. It used authenticated encrypted TCP over localhost. In a [visible edit test](../docs/DeviceSync.md#did-the-change-appear-on-both-screens), both task lists displayed a new title from the Mac without a manual refresh. In [four timed runs](../docs/DeviceSync.md#measured-delivery-time) both simulator apps confirmed all 120 saves, with a median of 293.5 ms to confirmation from both databases. Actual Bonjour discovery, Keychain pairing, Wi-Fi changes, physical device performance and signing require separate device tests.

[Shared model list](Core.sources) · [Project generator](../scripts/mobile/project.py) · [Annotated captures](../scripts/tour/mobile.py) · [Development handoff](../docs/Development.md)
