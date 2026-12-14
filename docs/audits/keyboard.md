# Keyboard review

14 December 2026

## Reproductions and fixes

| Action | Observed before the change | Verified after the change |
| --- | --- | --- |
| Schedule an 80-minute Inbox task. Choose 1 hour, then **Date only** and press Return. | The save handler received the original 09:00 start and 80 minutes. | The handler receives the selected day, 60 minutes, no start time and no stale opening suggestion. |
| Open **Plan** with two eligible tasks. Uncheck the first suggestion and press Return. | The unchecked item still looked booked under **Left out**. Return submitted both tasks and an empty exclusion list. | The omitted row has an empty checkbox and no time. The planner writes only the remaining block. The omitted task stays unchanged. |
| Split 80 minutes by three open steps. Rename the first part, then press ⌘Return. | The visible edit was lost and the original step title was saved. | Reopening SQLite shows the edited title **자료 조사** and three parts lasting 27, 27 and 26 minutes. |
| Open **Add task steps** and disable Tasks while the sheet remains mounted. Press Return. | Both proposed steps were added. | The action stays disabled when either Tasks or Agents is off. Restoring both modules and unchecking one step adds just the other step. |

The planner now reads live controls and passes the displayed warnings or changes into its existing transaction checks. Excluded rows have separate identities so SwiftUI can discard their timed presentation. The split action rebuilds the proposal and compares it with the displayed parts before committing.

## Verification

Run `scripts/check-ui.sh` in a logged-in Mac session. The seven assertions in [KeyboardSafetyChecks.swift](../../Sources/Daymark/Platform/KeyboardSafetyChecks.swift) send clicks and keystrokes to invisible debug windows using a temporary SQLite database. The isolated source copy passed 132 native assertions, including these seven. `make check` passed 288 core tests and the CLI and MCP checks in that copy. These totals precede the concurrent Replan, Decisions and project folder changes.

Additional probes used disposable fixtures in a private build copy.

| Workflow | Result |
| --- | --- |
| Multiple selection | Complete changed two visible tasks. A third selected ID outside the filter remained open. |
| Batch capture | Editing one line and skipping another saved only the renamed task. A concurrent duplicate stopped the initial save. ⌘R refreshed the warning and ⌘Return saved just the retained row. |
| Imports and exports | With Tasks unchecked, Return selected only Notes for export. A separate import added one note. |
| Focus and project estimates | Return saved a Korean session note and a custom 47-minute estimate. A concurrent edit to a session note survived a stale save. |
| Search | Quick Return used the matching meeting task, template source and team assignment. |
| Team and worker approvals | Repeated Return stayed on team review. After Back and a recipient change, approval queued only the new member. Clearing both optional excerpts on a second worker review excluded the original request and answer. Disabling Tasks blocked a draft with a task attached. |

The approval probes used synthetic profiles and removed provider execution from the disposable build. They checked the queued records without contacting a provider. No live calendars, account credentials or personal workspaces were used. The desktop and dark split previews showed all three rows and the confirm action. Empty Planner and Tasks controls fit the 620 × 620 compact preview.
