# Independent visual review · first native build

Reviewed 24 rendered content views in three sets. The populated desktop views measure 1220 × 832. The dark views use horizontal navigation at 1110 × 770. The empty workspace uses 620 × 620. File references below are relative to the local `.audit` directory. The captures predate the toolbar alignment changes. Routines was in development and excluded.

The dashboard’s first two rows establish a useful rhythm. Today, Schedule, Focus, Review and Library share 16 pt gaps. The time labels line up within each list. The horizon survives the change from a full page to a widget. Keep this composition.

## Fix first

| Observation | Recommended change | Check |
| --- | --- | --- |
| In `dark/planner.png` the hour rules disappear below the 17:00 block. At x = 412, every pixel from y = 406 through 550 is the same color, including the 18:00 and 19:00 rules. | Draw a full physical pixel or more at aligned coordinates. Use a brighter rule on out-of-hours shading. Preserve the distinction between solid hours and dashed half hours. | At 1× and 2× scale, follow an empty evening slot horizontally from its time label to the right edge. |
| In `desktop/dashboard.png` Today shows four open tasks. Schedule says “1 left” because it counts only current and future timed blocks. The other two elapsed blocks still appear in Today. | Specify “1 block left” and distinguish an elapsed start from a missed deadline. Use the vacant area below the single block to expose today’s untimed work with a link to the planner tray. | A reader can account for all four tasks across both widgets. The link opens the same day. |
| In `desktop/focus.png` the recent list starts on Dec 8 even though the current date is Dec 14 and the header reports 25 min today. | Sort by session end descending before applying the 50-row limit. | The first row accounts for today's total even after importing older records. |
| In `compact/review.png` a selected day with zero completions has only a slightly heavier weekday label. All seven bars look identical. | Mark the selected label with a small accent underline or ring. Expose selected state for assistive technology. | Choose a second zero-value day. The selected day remains obvious when every value is zero. |

## Refine

- **Page edges.** In the desktop renders, the page title begins at x = 238. Focus starts at 286 and Review at 261. Both content columns center at 706 while the area between the title and header button centers at 714. Use a shared maximum width, account for the scroll gutter and align the heading with the constrained content. At 620 pt, the Focus task picker label starts at x = 125 while the illustration starts at 17. Give the picker a leading alignment.
- **Light palette.** The light Focus sun has a gray-brown fringe around its glow. Fade the warm color to zero opacity with the same hue. The declared muted label color on the light sidebar gives approximately 4.31∶1 contrast. Darken small sidebar labels to reach 4.5∶1. The corresponding dark-mode labels are easier to read.
- **Entry points.** The compact empty Library offers Import Markdown at the center while New note sits in the toolbar. Add a write action alongside import. Preserve one-tap access to examples near the empty Today widget. In the original horizontal dark header, nine unlabeled icons have room for names. Check the revised threshold with longer names and fewer enabled modules.
- **Links.** The widget title, task, note, day and agent-run routes are present in source. The Today title opens the Today scope, while its context-menu Open command goes to the general Tasks page. Share the title action between both entry points. The agent counts are plain text. If made interactive, route each count to its corresponding filtered list.

The review covered snapshots and route definitions. Live clicks, system traffic lights, keyboard focus and VoiceOver behavior require separate checks. Gray native controls in an inactive preview need comparison with the foreground app before changing their styling.
