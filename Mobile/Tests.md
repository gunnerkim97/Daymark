# Test Daymark on iPhone and iPad

Run these commands from the repository root. Use disposable simulators. Installation replaces the Daymark build on each selected simulator, and the checks may terminate an open Daymark process.

| Check | What runs | What it covers |
| --- | --- | --- |
| [Sync tests](#run-without-simulators) | macOS XCTest and iOS SDK typechecking | Replication, encryption, conflicts, permissions and real record validation |
| [Host trial](#run-without-simulators) | Three local Mac processes | Direct peer communication and catch-up |
| [UI tests](#exercise-the-interface) | XCUITest on iPhone and iPad simulators | Widgets, Quick add, Shortlist, Find time, reminders, navigation and search |
| [Store checks](#check-the-mobile-store) | Debug app on each simulator | Persistence, stale edits, reminder scheduling, search privacy, backups and an in-memory replica exchange |
| [Peer trial](#run-the-three-device-trial) | Mac command-line host and two simulator apps | Authenticated TCP between all three processes, including edits while the Mac is disconnected |
| [Visible remote edit](#verify-a-remote-edit-on-screen) | Mac host, two simulator apps and local text recognition | A remote rename reaches both open task lists without refreshing manually |

## Prepare the toolchain

Use a Mac with full Xcode, Swift 6, XCTest and the iOS SDK. The Mac helper targets macOS 14. The app targets iOS and iPadOS 17 or later. For simulator tests, install a compatible simulator runtime and create an iPhone and an iPad in Xcode. Simulator builds here use the checked-in shared `Daymark` scheme and require no personal development team.

If Command Line Tools is selected, point this shell at your Xcode installation. Adjust the path if needed. Keep this shell open for the following commands.

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -version
xcrun swift --version
xcrun --sdk iphoneos --show-sdk-version
xcrun --sdk iphonesimulator --show-sdk-version
```

## Run without simulators

```bash
scripts/check-device-sync.sh
scripts/mobile/check-peers.sh --host-only
```

The first command typechecks the original shared sources against the iOS 17 deployment target. It builds a temporary Swift package with [DaymarkSyncTests](../Tests/DaymarkSyncTests), [DeviceSyncRoundTripTests](../Tests/DeviceSyncRoundTripTests), the app's record validator and the mobile models listed in [Core.sources](Core.sources). Its scratch copies select the mobile model branches for execution on macOS. The second suite runs through this script and is outside the root package's test targets. Look for passing XCTest suites and a zero exit status.

To check civil dates across a daylight-saving transition, repeat the first command with `TZ=America/Los_Angeles` and `TZ=Asia/Seoul` as separate command prefixes.

The second command compiles a temporary host and starts three copies with separate databases. It exercises the [same exchange](#run-the-three-device-trial) as the simulator run. Expect `PASS three local host processes`.

### Evaluate recent records by meaning

Run `scripts/mobile/check-meaning.sh` on a Mac with the Swift compiler and installed Apple Natural Language assets. It uses synthetic records and denies network access. The test reports each language separately and exits with status 77 when an asset is unavailable. [Results and limits](../docs/audits/mobile-meaning.md) cover four suggestions per query. Simulator checks exercise the switch, asset messages, saved links and navigation.

## Prepare the simulators

Choose two **different** available device identifiers. Replace the two placeholders before running the boot commands. Keep the iPhone in portrait at compact width for the tab-bar test and the iPad at regular width with the sidebar visible.

```bash
xcrun simctl list devices available
PHONE='replace-with-iphone-udid'
PAD='replace-with-ipad-udid'
DD="$PWD/.build/mobile-tests"
APP="$DD/Build/Products/Debug-iphonesimulator/Daymark.app"
xcrun simctl bootstatus "$PHONE" -b
xcrun simctl bootstatus "$PAD" -b
```

## Exercise the interface

```bash
(
  set -e
  for DEVICE in "$PHONE" "$PAD"
  do
    xcodebuild -project Mobile/Daymark.xcodeproj -scheme Daymark \
      -configuration Debug -destination "platform=iOS Simulator,id=$DEVICE" \
      -parallel-testing-enabled NO -derivedDataPath "$DD" -jobs 2 test
  done
)
```

The [UI tests](DaymarkUITests/DaymarkUITests.swift) start fresh previews in English. Leave the app alone during gesture playback. Check the executed and skipped counts on each device. Compact width adds task creation and completion through tabs. Regular width adds sidebar navigation and linked project search. Each layout skips the other layout’s test. A single-column dashboard also skips resizing.

| Workflow on both layouts | What to check |
| --- | --- |
| Today | Long-press a widget, drag it and undo. Where space permits, resize and hide Tasks, then restore the default layout from Settings. |
| [Quick add](README.md#quick-add) | Type the English line and fill the Korean example in separate launches. Each preview saves one 45-minute task at 15:00. The Korean example tests parsing without requiring a Korean keyboard. |
| Wrong keyboard | Preview `dkssud`, choose `안녕`, undo the change and discard. Neither title should appear in the task list. |
| [Shortlist](README.md#choose-between-two) | Choose the second card twice. Open the first confirmed result and verify *Walk the north bank* in the editor. Cancel and compare the list’s counts, order and labels with the originals. |
| [Find time](README.md#find-time) | Create an Inbox task. Choose next week and review 09:00–09:30 before confirming. Check the block in Planner and the saved time in Tasks. |
| [Reminders](Alerts.md) | Set **15 min before**, save and reopen the task. Check that **Enable task alerts** is disabled in the preview. |
| [Search](README.md#search-and-follow-links) | Search for `lens` and open the connected task through its note. With Meaning initially off, switch it on and then off. Confirm that the direct and linked results stay available in both states. |

For Meaning, record whether the installed Apple English model compared excerpts or the app reported it unavailable. Both outcomes can pass this test. A fallback verifies access to text and links only. It cannot establish the quality of similar results. The preview requests no language downloads or notification permissions.

To rerun one test, insert `-only-testing:DaymarkUITests/DaymarkUITests/testFindTimeSchedulesInboxTaskAfterReview` before `test`. Substitute `testLongPressDragAndUndoOnToday` to rerun the gesture. Open the reported `.xcresult` in Xcode and check the preview screenshots attached to the workflow steps, including **Review time** and the Meaning status. Finish UI automation before launching any other check on the same simulator.

## Build and install the same Debug app on both

This step also works independently of the UI tests. Run it again after source changes. The simulator scripts use the already installed binaries.

```bash
xcodebuild -project Mobile/Daymark.xcodeproj -scheme Daymark \
  -configuration Debug -destination "platform=iOS Simulator,id=$PHONE" \
  -derivedDataPath "$DD" -jobs 2 build
xcrun simctl install "$PHONE" "$APP"
xcrun simctl install "$PAD" "$APP"
```

## Check the mobile store

```bash
scripts/mobile/check-store.sh "$PHONE" "$APP"
scripts/mobile/check-store.sh "$PAD" "$APP"
```

Each run checks the Debug markers, launches a preview and waits up to 60 seconds for a report ending in `PASS` and that run's UUID. [PocketChecks](Daymark/PocketChecks.swift) reopens the temporary SQLite store, verifies overnight plans and recurrence, checks for stale writes and dependency cycles, recovers diary drafts and a focus timer, and reads back a backup. It checks Korean search and linked notes, keeps private diary text out of general search and exchanges task and project frames between two local replicas in memory.

| Fixture | Conditions covered in the same run |
| --- | --- |
| [Quick add](Daymark/QuickAdd/PocketQuickAddChecks.swift) | Equivalent English and Korean schedules, literal text, keyboard correction and stale undo, project approval and changes between preview and save |
| [Shortlist](Daymark/Shortlist/PocketShortlistChecks.swift) | Duplicate titles, opening the confirmed task by ID without writes, changed filters, reopened prerequisites and remote completion |
| [Find time](Daymark/Schedule/PocketTimeChecks.swift) | Gaps, dependencies, overnight blocks, deadlines, repeat limits, elapsed starts, new conflicts and preservation of unrelated fields after reopening |
| [Task alerts](Daymark/Alerts/PocketAlertChecks.swift) | A simulated queue across midnight, rescheduling, completion, device opt-out, capacity and refill |
| [Meaning](Daymark/Search/PocketMeaningChecks.swift) | Synthetic vectors for English and Korean, language and record filters, privacy tags, keyboard repair, missing models, cancellation and session limits |

The alert fixture never contacts the system notification center. To check actual delivery and notification taps, follow the [separate device procedure](Alerts.md#timing-and-verification) on a signed test device.

## Run the three-device trial

```bash
export DAYMARK_PEER_APP="$APP"
scripts/mobile/check-peers.sh "$PHONE" "$PAD"
```

Use the exact Debug app installed in the previous step. With `DAYMARK_PEER_APP` set, the script compares both installed code files to that local build before launching Daymark. It also checks that the first simulator is an iPhone and the second an iPad, compares the two installed code hashes and prints the SHA-256. Save the hash and source revision with your results. The hash covers the main Debug code. It excludes resources and the bundle’s separate signing metadata.

Keep both simulators booted, unlocked and in the foreground. The command compiles a [Mac host](../scripts/mobile/PeerTrialHost.swift) and launches two [Debug preview peers](Daymark/PocketSyncTrial.swift). Each peer opens its own temporary database.

1. The Mac schedules a Korean-titled task at 14:00. The iPhone completes it. The iPad creates a linked note.
2. The Mac disconnects. The iPad edits the note. The iPhone receives that edit and records two pages for a habit. The iPad receives the check-in directly.
3. The Mac reconnects, receives both changes and renames the completed task. The peers verify the final records, transfer counters and absence of outstanding conflicts.

Expect `PASS Mac host and two simulator app processes`. Each stage has a timeout. The script reports the last available stage, peer counts and loopback ports. Reinstall matching Debug builds if the script reports a missing marker or a stalled handshake. The script terminates its previews and removes its coordination directories on exit.

### Measure delivery to both peers

```bash
scripts/mobile/check-peers.sh --timing "$PHONE" "$PAD"
scripts/mobile/check-peers.sh --timing --host-only
```

The first command measures two installed simulator apps. The second uses three Mac processes. After catch-up, the Mac saves 30 successive titles for the same task. Each save begins at a different offset after the prior confirmation to sample different points in the sender’s half-second cycle. The next edit waits for both peers to read the exact current title. The test restores the final title on all three peers.

One monotonic clock measures elapsed time from just before the Mac save through confirmation from the slower peer. The interval includes the local write, transport, receiver commits, checks at 10 ms intervals and small progress files. The output gives each time, the median, nearest-rank 95th percentile and maximum. A missing edit fails the run. These timings describe an established connection and a small database. Screen refresh, discovery, physical Wi-Fi, and simultaneous edits are outside this measurement.

### Verify a remote edit on screen

Use the same freshly installed Debug build on both simulators. Keep the apps in the foreground and leave **Tasks** open throughout the trial. The script selects this page automatically.

```bash
DAYMARK_PEER_APP="$APP" scripts/mobile/check-peers.sh --screen "$PHONE" "$PAD"
```

After the three-device exchange, the Mac reopens the test task as **Order paper samples**. Both apps wait for their normal foreground refresh to show that task ID and title in the store backing the list. Each captures its own active preview window. The Mac then renames the same task **Book studio visit** and waits for both updated windows before restoring the completed record.

The [local Vision check](../scripts/mobile/PeerScreenCheck.swift) looks for the Tasks controls and the expected title in each capture. A missing title or a visible stale title fails the trial. Look for two passing screen checks and `PASS Mac host and two simulator app processes`. The script prints a directory under `.audit/mobile/` containing the four synthetic window PNGs. Inspect these files if recognition fails. The script keeps the images separate from temporary invitations and coordination files.

To refresh the illustration, use ImageMagick 7 with 16-bit or higher precision. After reviewing the four synthetic captures, run `python3 -B scripts/tour/sync.py --captures "$CAPTURES"` with the printed directory. Inspect [the illustration](../docs/images/sync-visible.svg) and rerun with `--check` to check each original image hash and the four lossless crops. Without a captures directory, `--check` uses only Python and the embedded crops.

Run this separately from `--timing`. The screen check allows time for list animations and tests the visible result. It does not measure display latency. It needs the iPhone and iPad simulators and cannot run with `--host-only`.

### Scope of the trial

The processes use the real `SyncSession` protocol on TCP sockets explicitly bound to `127.0.0.1`. Temporary files carry a fresh invitation, endpoint offers and progress signals. Records travel over authenticated encrypted connections. Never supply a personal invitation or publish the temporary files. The Debug simulator's loopback listener skips the additional local-link classification check because the simulator can reject another simulator on localhost. Normal LAN listeners retain that check.

The test bypasses Bonjour discovery and Keychain storage. It cannot establish whether a particular Wi-Fi network allows device discovery, whether a person grants Local Network access, or whether a physical device can restore a saved pairing. Mobile sync pauses in the background. A physical-device check needs an appropriately signed build, a development team and provisioning for those devices. The simulator app and test scripts cannot install a device build.

## Inspect a preview page

After installing the Debug build, choose one page and launch a fresh preview. The extra database override prevents an accidental fallback to the usual workspace.

```bash
PAGE=habits
SIMCTL_CHILD_DAYMARK_MOBILE_PREVIEW=1 \
SIMCTL_CHILD_DAYMARK_MOBILE_PAGE="$PAGE" \
SIMCTL_CHILD_DAYMARK_DATABASE=/dev/null/DaymarkPreview.sqlite \
  xcrun simctl launch --terminate-running-process "$PHONE" app.daymark.mobile
```

| Pages | Values for `PAGE` |
| --- | --- |
| Today, Arrange, Tasks, Planner and Notes | `dashboard`, `arrange`, `tasks`, `planner`, `library` |
| Projects, Habits, Diary and Focus | `projects`, `habits`, `diary`, `focus` |
| Connections and Settings | `map`, `settings` |
| Quick add, Search and Sync devices sheets | `quickAdd`, `search`, `sync` |

Substitute `"$PAD"` for the sidebar layout. Each preview starts with sample records, a fresh temporary SQLite file and reset preview preferences. The sync sheet can be inspected without attaching a real pairing. To prefill a search, set `PAGE=search` and add `SIMCTL_CHILD_DAYMARK_MOBILE_QUERY=lens` to the launch environment. Use only disposable examples. Wait for the selected content to appear before capturing an optional screenshot.

```bash
mkdir -p .audit/mobile
xcrun simctl io "$PHONE" screenshot ".audit/mobile/phone-$PAGE.png"
```

### Check a Korean search by hand

1. Launch `PAGE=quickAdd`, enter `한글 교정 #인쇄` and choose **Add task**. Stay in the same preview so the task remains available.
2. Open global search. Enter `gksrmf` using the English keyboard. The query should stay unchanged until you tap **Search for 한글**. Confirm that the Korean task appears.
3. Switch **Meaning** on and search for `문서 수정`. Record the Korean model status and open any suggestions to check them. The exact suggestions depend on the installed model.
4. Search for `#인쇄`. Check that the task still appears and the status explains that tags use text search.
