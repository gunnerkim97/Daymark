# Test Daymark on iPhone and iPad

Run these commands from the repository root. Use disposable simulators. Installation replaces the Daymark build on each selected simulator, and the checks may terminate an open Daymark process.

| Check | What runs | What it covers |
| --- | --- | --- |
| [Sync tests](#run-without-simulators) | macOS XCTest and iOS SDK typechecking | Replication, encryption, conflicts, permissions and real record validation |
| [Host trial](#run-without-simulators) | Three local Mac processes | Direct peer communication and catch-up |
| [UI tests](#exercise-the-interface) | XCUITest on iPhone and iPad simulators | Widgets, task editing, navigation and search |
| [Store checks](#check-the-mobile-store) | Debug app on each simulator | Persistence, linked records, privacy, backups and an in-memory replica exchange |
| [Peer trial](#run-the-three-device-trial) | Mac command-line host and two simulator apps | Authenticated TCP between all three processes, including edits while the Mac is disconnected |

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

The [UI tests](DaymarkUITests/DaymarkUITests.swift) start fresh English-language previews. They exercise long-press, drag and Undo, widget resizing, hiding and restoration, and opening a task from a note search. Compact width adds task creation and completion through tabs. Regular width adds sidebar navigation and a linked project search. Check the executed and skipped counts for each device. The suite skips layout-specific checks when their controls are absent, including the resize check on a single-column dashboard. Leave the app alone during gesture playback.

To rerun just the drag test, insert `-only-testing:DaymarkUITests/DaymarkUITests/testLongPressDragAndUndoOnToday` before `test`. Open the reported `.xcresult` in Xcode to inspect failures. Finish UI automation before launching any other check on the same simulator.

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
| Search and Sync devices sheets | `search`, `sync` |

Substitute `"$PAD"` for the sidebar layout. Each preview starts with sample records, a fresh temporary SQLite file and reset preview preferences. The sync sheet can be inspected without attaching a real pairing. Wait for the selected content to appear before capturing an optional screenshot.

```bash
mkdir -p .audit/mobile
xcrun simctl io "$PHONE" screenshot ".audit/mobile/phone-$PAGE.png"
```
