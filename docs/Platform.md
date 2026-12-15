# Daymark module guide

Use this with the [contributor checklist](../AGENTS.md). The Mac app and `daymarkctl` share DaymarkCore and the same local SQLite workspace. The Swift 6 package builds them in Swift 5 language mode for macOS 14 or later. SwiftUI renders the modules. AppKit handles windows, menus, keyboard events and operating system integration.

The iPhone and iPad app builds separately from [Mobile/Daymark.xcodeproj](../Mobile/Daymark.xcodeproj) for iOS and iPadOS 17 or later. Its SwiftUI views use `PocketStore` to read each device’s own workspace. Mobile search and Connections follow local records and saved links. The Rust memory index, model integrations and MCP server run on the Mac.

## Trace one feature before building your own

Daymark compiles its Mac modules into the app. Start with one small part of [People](People.md), the **Due** count. From the repository root in a logged-in Mac session, render the widget and its destination together.

```sh
DAYMARK_PAGES=peopleCard,peopleDue scripts/preview.sh people-example 1220 832
```

Compare the two images in `.audit/people-example/`. The [preview fixture](../Sources/Daymark/Platform/PeopleFixture.swift) gives Mina an overdue promise and a reply due today. She counts once. The [README illustration](images/people-due-widget.png) is the `peopleCard.png` from this command.

1. Follow the count in [PeopleWidget](../Sources/Daymark/Modules/PeopleWidget.swift). It opens [PeoplePage](../Sources/Daymark/Modules/PeoplePage.swift) with the `.peopleDue` filter. A name opens one profile by ID.
2. Trace [PersonRecord](../Sources/DaymarkCore/PersonRecord.swift) into [PeopleReport](../Sources/DaymarkCore/PeopleReport.swift). The page and [CLI](../Sources/DaymarkCLI/PeopleAPI.swift) use the same `matching` query. Today includes overdue items. A future column covers just that date.
3. Find `.people` in the [module registry](../Sources/Daymark/Platform/Modules.swift) for its metadata, page and widget, then check the [sidebar group](../Sources/Daymark/Platform/SidebarGroups.swift) and [Settings preview](../Sources/Daymark/Modules/Settings.swift).
4. In the first [People test](../Tests/DaymarkCoreTests/PeopleTests.swift), give Ada another promise due today. Expect four reasons instead of three and keep the count at one person. Run `make check` to exercise the core and the [isolated CLI and MCP tests](../Tests/CLI/people.py).

For your first module, reuse the shell's margins and keep the saved module ID stable. Test hiding the widget and disabling the module separately. Only the second should remove the page.

## Start with a question

A widget should answer one question at a glance. Write it down before drawing a card. Decide how the person looking at it can inspect the answer or act on it. Compare three examples.

| Widget | What the person sees | Where a click goes |
| --- | --- | --- |
| Today | Planned count, time left and individual tasks | The title opens today's tasks. A name opens that task. The circle toggles completion with Undo. |
| Last 7 days | Seven bars, exact count per day and total focus time | Each day opens its review, including zero days. |
| Projects | Progress and next target for each project | A project opens its timeline at the chosen date. |

Build both views from one definition of completion, time and status. If a widget needs a faster projection, test it against the page query. See `RoadmapSummaryTests`. Reserve the full details for the page. Use measured values, expose missing data, and give the empty state an action a person can use right now.

## Register the feature

1. Add a stable case to `Sources/Daymark/Platform/Modules.swift` before Settings. Keep existing shortcut positions stable. Supply the name, an SF Symbol available on the deployment target, an adaptive color and a purpose in one sentence. Choose its sidebar section. Workspace modules belong to one SidebarGroup in SidebarGroups.swift. Studio is the fallback. Expand every group when testing links and verify that the current destination remains visible after folding it. Its description also powers search in Browse modules. Test a distinctive word from the description, check the two-column preview, then star the module, disable and re-enable it. Favorites keep their place in either navigation layout. Leave dashboard order independent.
2. Register both `FeaturePage()` and `FeatureWidget()` in the exhaustive switches. Each is a SwiftUI view with `@EnvironmentObject var model: Workspace`. Keep them in the feature's files under `Sources/Daymark/Modules`.
3. Add a schematic to `ModulePreview` in Settings. Use the widget's actual visual structure. Check the explanation, on/off state and widget controls in both appearances.
4. Add routes from the widget, search, menus and related records. Use `model.go(.projects, id: project.id, date: day)` as the pattern. A specific filtered metric can pass a `PageSection`. Observe `model.location` with an initial value so changing the destination on an already visible page also works. A plain title link clears earlier detail selection.
5. Check `model.enabled(...)` before offering a route or scheduling a side effect. The user can disable the feature or just hide its widget. Saved dashboard arrangements leave feature switches unchanged. Each new widget remains in the chooser until added. Include it in a relevant starting layout and verify an older two-card board still has exactly two cards after an upgrade. Disabling a module preserves data and is independent of MCP permissions.
6. Add a short guide and an isolated fixture for a useful empty state, a normal workday and an overloaded one.

## Visual contract

The shell owns the title, horizontal margins, navigation and space for the page. The page supplies its own scroll view where content can overflow. Never add another page heading. `ModuleToolbar` arranges actions with a 36-point minimum height. Use one visible primary action and a labeled menu for secondary actions. Existing controls handle hover, focus and accessibility.

| Surface | Geometry and behavior |
| --- | --- |
| Window | Minimum 610 × 555 pt. Automatic navigation becomes horizontal below 880 pt. A forced sidebar fits from 735 pt. |
| Page | Margins of 17, 24 or 30 pt according to available width. Test at around 520 pt of content width in sidebar mode. |
| Widget | The shell supplies heading, link, paper surface and 18 pt insets. The content area is 56.5 pt high for Glance, 200 pt for Standard and Wide, and 487 pt for Tall and Large. Test at widths of 234, 300, 530 and 950 pt. |
| Grid | One to four columns, 270 pt target minimum and 16 pt gaps. Automatic layouts follow reading order. Manual layouts allow empty cells. Wide and Large request two columns. Two Glance cards and one gutter equal a Standard card. |
| Type | System text near 13 pt, 15 pt semibold group headings, 12 pt for secondary labels. Use monospaced digits for changing numbers. |
| Color | `.ink`, `.mutedInk`, `.line`, `.canvas`, `.paper` and `.wash` handle neutrals. Use `.brand` for actions. Convey status with a label or symbol as well as color. |

Separate the task, the person doing it, the state and the timing. Use a short title, optional preview, small `InfoTag` labels in a wrapping `TagFlow`, or a `Fact` with a stable number column. Avoid joining independent facts into a string of words and punctuation. Give metadata an overflow count when the complete list belongs on the detail page. Group related choices with one `.panel()`. Keep paragraph text readable without excessive badges.

Use `IconButton` for small actions with names and tooltips. Use `EmptyPanel` and a useful first action for new users. Prefer native pickers, sheets and text editing. Make Return, Escape, keyboard selection, and a keyboard alternative for drag gestures work. Do not take ⌘Z away from the text editor. Keep a stable reading order, expose chart values to VoiceOver and respect Reduce Motion.

## Data and collaboration

Use a `Record` with a UUID, a unique stable `kind`, Codable, Equatable and Sendable. Give old data a safe decoding path. Use `CivilDay` or `RequiredCivilDay` for floating plan dates and ordinary `Date` for instants. Save links by UUID. Preserve missing references honestly. Keep credentials in Keychain, never in records or logs. Document what the portable archive includes and any full-backup-only data.

The shared `Workspace` exposes `items(T.self)`, `item(T.self, id:)`, `tasks`, `projects`, `prefs` and a minute clock. Views should use these cached reads. Compute summaries once per input change. Keep networking, expensive I/O and large parsing jobs outside the main actor. For background writes, call `model.reload()` when you return or let the next database version tick update the view.

Use `model.write` for a short synchronous transaction, or put reusable operations in DaymarkCore. Compare the latest item with the reviewed snapshot inside the write transaction. A preview must remain valid at commit time. An undo should preserve edits and check links made since the write. Return a useful error when the user needs to review a conflict. All writers use `Database.save` and `delete`. Do not modify JSON rows in place. The immutable record snapshots depend on each replacement receiving its own sequence number.

Declare tool fields in `Sources/DaymarkCLI`. The same declarations should validate JSON and flags and supply the MCP schema. Keep callers read-only by default, distinguish writing from contacting models, and keep configuration outside the MCP catalog. Bound results, paginate long lists and expose the provenance of gathered context. See [the command guide](CLI.md). A new MCP tool enters the full catalog at its declared access level. [Focused presets](MCP.md) require an explicit name in MCPToolCatalog.swift. Review cross-record data first, then update the independent expected lists in Tests/CLI/mcp_presets.py and verify both protocol revisions.

### Share a feature across devices

For a new DaymarkCore file needed on mobile, add its basename without the extension to [Core.sources](../Mobile/Core.sources). Run `python3 -B scripts/mobile/project.py` from the repository root to regenerate the Xcode project. Check that both apps interpret dates, statuses and missing links the same way.

New record kinds stay local by default. [Device sync](DeviceSync.md) exchanges only categories enabled by both peers. Before adding a kind, review all fields and references for private data. Update `SyncReplica.supportedKinds` in DaymarkSync, `SharedRecord` and its validator in `Sources/Daymark/DeviceSync/DeviceSync.swift`, and the category controls. Test rejection of invalid records and disabled categories, offline edits, conflict recovery and deletions.

## Verify the complete route

Run from the package root with Command Line Tools or Xcode.

```sh
make check
scripts/check-ui.sh
scripts/check-widget-placement.sh
DAYMARK_RUNS=1 DAYMARK_PAGES=dashboard,projects scripts/preview.sh sample 1220 1310
DAYMARK_LAYOUT=sidebar DAYMARK_LONG=1 scripts/preview.sh narrow 735 675
DAYMARK_LAYOUT=horizontal DAYMARK_DARK=1 scripts/preview.sh dark 1110 770
DAYMARK_EMPTY=1 scripts/preview.sh small 610 555
scripts/benchmark.sh 10000
```

The native tools require a logged-in Mac session. They create isolated fixtures and offscreen windows. Inspect images in `.audit/`. Verify the exact linked day, filter, selection and count after a click. Test long names, Korean input, empty data, real errors, reduced motion, keyboard-only use and disabled neighbors. The synthetic benchmark reports specific operation timings. It does not measure screen drawing or model latency. Read [the release steps](../README.md#build-from-source) before packaging.

For mobile or shared changes, use full Xcode with the iOS SDK. Run `scripts/check-device-sync.sh` for iOS typechecking and isolated sync tests over loopback. Follow the [mobile test guide](../Mobile/Tests.md) for simulator and peer trials. Use `DAYMARK_MOBILE_PREVIEW=1` in Debug to open a temporary sample workspace without attaching the saved pairing. Verify Bonjour discovery separately on a local network with test devices.

## Widget sizes and alternate views

A [widget size](WidgetSizes.md) describes the preferred footprint. The single source of truth for supported sizes is `Preferences.sizes`. New modules begin with Standard and Wide. For a Glance action, add the module to `BoardItem.supportsGlance` and the matching branch in `WidgetGlance`. Verify that each count or row opens the same filter or record as the page. A second DashboardStyle also enables Tall and Large, which display both views. Register the alternate view, title, symbol, explanation, Glance behavior and navigation in the widget files.

In automatic layouts, `WidgetMosaic` preserves the existing grid whenever all cards share a height. With mixed heights it places each card into the first shortest column and chooses widths that fit without internal gaps. The rendered dashboard and saved layout diagrams share the same placement. Test both sides of the 556, 842 and 1128 pt content widths, including a permanent scrollbar.

Manual positions in `widgetPositions` use a column count and stable `BoardItem.id`. Coordinates start at zero and each row spans half the height of a Standard card plus its share of the gutter. Keep the original layout unchanged during a drag. Save the full result, including displaced cards, in one transaction at drop. **Auto-fit** clears the active column count. A list reorder clears positions for every width. Verify cancellation, [keyboard movement](Keyboard.md#arrange-the-dashboard), Reduce Motion, undo and restored named layouts.

The existing width fields cover Standard and Wide. Optional `widgetSizes` stores the other choices by stable card identifier. Optional companion markers let a module’s other view occupy its own position. Module switches and disabled dependencies control what can appear. Both are preserved in the local database and full backups. No widget settings are included in content exports.

## Pinning records

A standard widget uses `BoardItem(.tasks)`. A personal card uses `BoardItem(.tasks, savedViewID)` for saved views and `BoardItem(taskID: id)` for individual tasks. A pin in Preferences or a saved layout stores only the item, position, width and visibility. Never cache private text in layout preferences. `Preferences.board` combines ordinary widgets with pins. Use `visibleBoard` when rendering. Use `model.adjustPin(item, add: true)` for an undoable change.

For another kind of [live card](Pins.md), add it to `BoardItem.supported`, resolve its title, and supply a symbol and noun. Register the search in PinChooser and the body in BoardContent. Route the header to the precise record. Use PinToBoard in the source's contextual actions. Test a renamed record, a deleted or archived record, a hidden pin, a disabled module, and a layout round trip. Include its title click in InteractionChecks. A disabled module must never leak its pinned record names through the editor.

## Keep the columns stable

For a list of labels followed by two or more values, share the column widths across the entire list. A SwiftUI Grid with first-baseline alignment and trailing numeric columns is a good fit for a bounded set. A scrolling collection can use one set of measured widths or a common row component with the same reserved widths in its header and body. Let the descriptive label wrap first. Use tabular digits and place trailing actions on a consistent axis. Test different digit counts and decimal lengths on consecutive rows. Look at the previous column when the final value changes from 8.25 to 7.5.

Sidebar rows share a 19-point leading glyph, 10 points between glyph and label, and an accessory axis 18 points inside the trailing row edge. Use SidebarValue for counts. Compare single- and multi-digit counts, group chevrons, the grid, saved view options and project actions in the same window.

The scrolling part of the sidebar uses `SidebarRows`. A new row or heading should honor its proposed height so revealing a lower shortcut leaves a full first row. Dashboard and Settings stay outside the scrolling list. Check both sides of the 742-point height change. To test automatic reveals, keyboard navigation and restoring a disabled widget in an isolated workspace, run `DAYMARK_SIDEBAR_CHECKS=1 DAYMARK_PAGES=projects scripts/preview.sh sidebar 1220 860`.

## Contribute source evidence

An enabled module does not imply consent to indexing. Use the [Memory provider guide](MemoryProviders.md) for a typed adapter, a separate permission switch, parent checks and synthetic tests. Claims from structured fields preserve their exact origin. Named entities can connect records. Scalar values such as a shared status stay at the end of a path.
