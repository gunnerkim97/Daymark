# Independent visual review · second native build

Reviewed commit `77b52c1` on December 14, 2026 in a clean archive with temporary databases. These findings describe that revision. Later dashboard editing and agent team changes are outside this review.

## What reads well

On the 1220 pt desktop, the title and content start at x = 238. Dashboard cards share 16 pt gaps and consistent row heights. The Tasks list separates titles, project and step labels, and right-aligned dates. The zero-value underline in Review makes a selected day easy to find. The Focus illustration works at both sizes.

Quick Capture wraps a bilingual title and groups the planned day, start and duration. Two removable tags and a “+3” control fit the compact editor. Triage pairs actions with keyboard hints. The Library graph has a readable legend. Agent answers use numbered steps, quote highlighting and table columns, so a reader can scan for a decision.

## Fix first

| Where | Observation | Recommendation and check |
| --- | --- | --- |
| Tasks, 735 pt with sidebar | A long Korean title gets one truncated line above four lines of metadata. The row reaches 128 pt beside 63 pt neighbors. The completion ring carries priority through color alone. | Give the title two lines and collapse excess tags behind a count. Keep a visible priority cue and label the deadline. Test a task planned today with yesterday’s deadline and five tags. |
| Agents, empty workspace | “Coding tool” lists four tools including Gemini CLI. Its button opens Codex setup. The local and API options also preselect one provider. | Let each name open its own form. In Gemini CLI setup, mark the matching Neon, Carbon, Hydrogen or Argon preset with a check and an accessible selected state. Clear that state for a custom ID. |
| Routines widget | The failure count covers all currently failed jobs. The action selects only the first one. | Open a filtered list of failed jobs. Verify that two failures show two jobs even when a third job has recovered from an earlier failure. |
| Light tags | Estimated contrast over white at 10% fill ranges from 4.12∶1 for coral to 4.35∶1 for amber. Tide and green also fall below the 4.5∶1 design target. | Darken small foreground labels in light mode and check nested card tints. Preserve the dark palette, which exceeds 5.4∶1 in this calculation. |

## Refine

- **Agents.** Separate queued and running totals. Give blocked work a clickable “Needs you” count. Keep the next action readable when an agent has a long English name. Label usage bars “Runs by day”.
- **Research.** Add a disclosure cue to the compact question row. The Settings preview repeats the Tasks schematic. A reading progress ring beside a highlighted excerpt would identify Research.
- **Review.** The one-task move reports “Moved 1 tasks without fixed times”. Use “Moved 1 task” and explain when the move clears a start time.
- **Window edges.** At 610 pt the Tasks, Focus and Review bodies end at x = 576 while their toolbars end at 593. Account for the 17 pt scroll gutter when aligning controls. Retain horizontal navigation’s label threshold. A trial at 94 pt per item stranded the last letter of Dashboard on a second line at 1071 pt.

## Evidence and limits

The first 61 captures covered ten pages in light, dark horizontal, compact empty and forced-sidebar layouts, plus individual panes. To reproduce two populated sets from the reviewed revision, run

```sh
swift build -j 2 --product Daymark
SKIP_BUILD=1 DAYMARK_RUNS=1 scripts/preview.sh wide 1220 1000
SKIP_BUILD=1 DAYMARK_RUNS=1 DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal scripts/preview.sh horizontal 1110 770
```

Additional tests used a disposable copy with longer English and Korean fixtures. All 12 offscreen AppKit click checks passed. Today, Schedule, Focus and Review opened the expected pages. The selected bar opened December 9. A Library row selected a saved note. Research, the blocked agent, the next routine and the sidebar project selected the expected records. Quick Capture’s Details click and Command-Return preserved the bilingual title, time, duration, priority, tags and project. Return created one task and closed the capture.

In two of five cold dark horizontal captures, Planner lost the entire evening grid and tint. Every pixel at x = 415 from y = 425 through 735 matched. With a transparent test window constrained fully offscreen, all 24 captures across six launches showed the grid. Check the foreground app at 1× and 2× before changing line weights. Foreground resizing, live services, VoiceOver and system shortcuts remain unverified here.
