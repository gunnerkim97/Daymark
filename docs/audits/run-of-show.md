# Run of show acceptance notes

The [operator guide](../RunOfShow.md) includes native screenshots of the clock, delay test, cut review, panel and history. The sample show is a synthetic evening screening. The operator clock in the fixture is independent of the Mac’s time.

## Reproduce the checks

```sh
swift build -j 3 --product Daymark
swift build -j 3 --product daymarkctl
python3 -B Tests/CLI/show.py "$(swift build --show-bin-path)/daymarkctl"
DAYMARK_SHOW_CHECKS=1 DAYMARK_PAGES=dashboard scripts/preview.sh show-checks 1220 1000
DAYMARK_PAGES=show,showHistory,showMini,showCard,showWide,showCuts,showDelay,showPlan,showEditor,showPaste,showNew,showDraft scripts/preview.sh show-final 1220 884
DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal DAYMARK_SHOW_SCENE=cut DAYMARK_PAGES=show,showHistory,showCard,showMini,showEditor,showDelay scripts/preview.sh show-dark 1110 770
DAYMARK_LONG=1 DAYMARK_SHOW_SCENE=hold DAYMARK_PAGES=show,showPlan,showCard,showMini,showCuts,showEditor,showDelay scripts/preview.sh show-small 610 555
DAYMARK_SHOW_SCENE=plan DAYMARK_LAYOUT=sidebar DAYMARK_PAGES=show,showDelay,showEditor,showStart,showHistory scripts/preview.sh show-plan 735 675
DAYMARK_EMPTY=1 DAYMARK_PAGES=show,showCard,showNew scripts/preview.sh show-empty 620 620
```

The preview script uses invisible native windows. CLI tests create a temporary workspace and set `DAYMARK_DATABASE`. Core methods live in `ShowTests.swift` and are discovered by `scripts/check-core.sh`.

## Findings and fixes

| Exercise | Result |
| --- | --- |
| Inspect a live card at 234, 300, 530 and 950 pt of content width. Click the current cue, second strip segment and fixed start. | Each route opens the expected running order and cue ID. |
| Hold the interview. Keep the screening at 19:30. Review the 19:23 and 19:25 projections. | Five minutes of questions and two of reset can be cut. Keeping questions uncut preserves their ten minutes. At 19:25 even both cuts leave a two-minute delay. |
| Press ⌘Return, ⌘Z, then ⌘Return at one clock reading. | An early build kept the previous keyboard action. The store refused the stale version. Binding the controls to each live revision fixed the next deliberate call. Auto-repeat and another window’s stale call are rejected. |
| Click Hold in the small panel and open a second workspace on the same fixture. | The held cue and the original deadline survive reopening. No Focus session is written. |
| Change the saved order while a review is open. | Version checks preserve the newer edit. Applying cuts affects only the active run. Restoring one measured length leaves the historical record intact. |
| Compare history bars with hold and fixed-time badges. | Badges originally shifted the origin. They now sit beside the title. Every bar starts in the same column at zero. |
| Inspect narrow layouts and dark appearance. | The controls wrap to the next row. Long Korean and English titles truncate with help text. The planning table uses separate start and end columns at wide sizes. |
| Turn off just the widget, then the whole module. Re-enable it. | Hiding the widget leaves the page intact. Disabling hides operator entry points and preserves the cue. Earlier dashboard preferences discover the new module. |
| Export and recover orders through JSON and a SQLite backup preview. | Closed runs and plans round-trip. Selective recovery never starts an in-progress clock. Duplicate IDs preserve local work. |

## Verification scope

The focused core suite covered seven show methods under Asia/Seoul and America/New_York. The wider local assertion run passed 58 methods across orders, archives, backups, People, Canvas and Focus. Native fixtures passed 34 checks, including real synthetic mouse and keyboard events. CLI and both supported MCP revisions covered disabled write access, proposal drafts, agenda copies, protected cuts, invalid input and daylight saving transitions. An additional temporary run created through DaymarkCore verified live and partially completed reports over the same three interfaces.

The visual check used offscreen views. Full foreground window placement across multiple displays and a physical event were outside this check. No calendar, Keychain, live model, clipboard write or external event controller was used.
