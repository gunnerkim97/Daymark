# Working on Daymark

Daymark is a native, local-first productivity app for macOS 14+, iOS 17+ and iPadOS 17+. The Swift package builds the desktop application, the DaymarkCore library and the daymarkctl CLI/MCP server. All three use the same SQLite workspace. Read [the platform contract](docs/Platform.md) and the relevant module guide before changing behavior. The checked-in sources define the current API.

## Start a change

1. Trace the person’s action from the dashboard into a page, then trace the same records through the CLI. Keep one meaning for a task, date, status or usage figure.
2. Make changes inside the selected module and its core. During parallel work assign one person to the shell, module registry, settings and routing. Keep builders in independent SwiftPM scratch paths. Copy an in-progress package into an ignored build folder if another worker is writing incomplete sources. Include `Companions/Changes`, `Integrations` and `docs/examples` alongside the usual sources, scripts and tests.
3. Use a new temporary directory and set `DAYMARK_DATABASE` for all CLI experiments. Treat the default database, live calendars, Keychain, model accounts and local server profiles as private. Use fixtures in tests. Avoid automatic network contact, sign-in changes or model charges.
4. Small, reversible changes first. Explain the scope of any export or external request in the UI. Imports must preserve local work. A model response is a proposal until a person chooses to apply it.

## Work across devices

- For the universal [iPhone and iPad app](Mobile/README.md), open the shared Daymark scheme in `Mobile/Daymark.xcodeproj`. Keep portable models in DaymarkCore and list their filenames in `Mobile/Core.sources`. Regenerate with `python3 -B scripts/mobile/project.py` when that list or the generator changes. The mobile, device settings and transport directories are synchronized Xcode groups.
- Use [the mobile test guide](Mobile/Tests.md) and disposable simulators. Never pair a real device or use an existing group for a preview. Verify normal empty launch, compact and regular layouts, an actual gesture, and the matching screen after a remote edit. Respect Dynamic Type, Reduce Motion and larger hit targets.
- [Device sync](docs/DeviceSync.md) is opt-in per category. Validate incoming records, stale editor saves and deletion behavior across all writers. A new record type starts local. Check the backup exclusion list when changing sync schema objects. Keep group invitations, temporary reports and user settings out of version control.

## Add a module

- Add a stable `ModuleID` case in `Sources/Daymark/Platform/Modules.swift`, its title, SF Symbol, adaptive color, one-sentence purpose and workspace section. Register the SwiftUI page and widget in the exhaustive switches. Preserve old raw values. Check keyboard numbering and horizontal navigation after adding a case.
- Put persistence and algorithms in `Sources/DaymarkCore`. Use an immutable UUID and a unique `Record.kind`. Add optional fields or backward-compatible decoding for previously saved data. A planned day is a civil date, and a completion or run time is an instant. Test both in two time zones.
- Build the page and widget in `Sources/Daymark/Modules`. Use `@EnvironmentObject var model: Workspace`. Read shared records, use the same core queries in both views and let the shell own title, surface and spacing. Never invent placeholder activity. Offer a useful action for no data.
- Give the widget one question it answers. Use real quantities and units, visible labels and VoiceOver values. On a chart, start bar length at zero and label a selected day even if its value is zero. A count opens its matching filter. A row or chart mark opens the exact record or day. Provide a separate target for destructive actions. Support a keyboard alternative to dragging.
- Turning off a module removes its navigation, search results, active entry points and widget while preserving its records. Check any scheduled work. Hiding only a widget leaves the page intact. Add a recognizable schematic to `ModulePreview` in Settings and verify existing preferences include new modules. Include the new screen in the [offline guide](docs/OfflineGuide.md#regenerate-the-file).
- For tools, add a typed command schema and validated execution path under `Sources/DaymarkCLI`. Choose read, proposal, write, model or CLI-only access. MCP must remain read-only by default. Do not write diagnostics to MCP stdout. Cover the CLI and both MCP revisions with isolated fixtures.
- For a new data type document backup, recovery, export and removal behavior. Consider inclusion in the portable archive if it represents authored content. Do not put credentials in the workspace. Read-modify-write operations belong inside a short transaction. Recheck the version before undo or applying a plan.

## Layout and acceptance

The horizontal margin comes from Shell. Do not apply it twice. Page toolbars use ModuleToolbar, compact icons use IconButton, and card content uses panel(). Use system text, tabular digits for changing numbers, semantic palette colors and system symbols available on macOS 14. Prefer controls with text when space allows. Focus rings, descriptive tooltips, keyboard paths and useful empty states are part of the feature. Respect appearance, contrast and Reduce Motion.

Run `make check` with Python 3.9 or later. Run `scripts/check-ui.sh`, `scripts/check-changes.sh` and `scripts/check-delivery.sh` separately in a logged-in session. The core script uses XCTest with full Xcode, and a local assertion runner under Command Line Tools. Keep test names discoverable and test setup portable. Use `scripts/preview.sh desktop 1220 832`, `DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal scripts/preview.sh dark 1110 770`, and `DAYMARK_EMPTY=1 scripts/preview.sh compact 620 620`. The renderer captures actual native content views in temporary databases. Images go to `.audit/`. Also resize manually at grid breakpoints. Recheck title and toolbar baselines, matching edges, long Korean and English names, disabled modules, empty charts and the smallest supported window. Record findings with reproductions. Review the widget after changing its page and the page after changing its widget.

Run `scripts/debug-app.sh` to exercise an isolated app with the development bundle identifier. Verify changes survive relaunch. Test real clicks and keyboard commands separately from snapshots. For release, use `scripts/package.sh` and verify the mounted image, both executable architectures and the checksums. The default ad hoc signature is intended for local use. Only publish with explicit repository and visibility instructions.
