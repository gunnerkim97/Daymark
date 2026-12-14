# Daymark visual review 10

I checked an empty workspace at the smallest window size and a planner’s workflow with several projects, a saved view, long Korean titles and a mixture of one- and two-digit counts. All screenshots and interaction checks used synthetic records in invisible Mac windows.

## A lower destination could cut through a label

Open **Projects** with the default sidebar groups at 1220 × 860. The scrollable area has 666 points between Dashboard and Settings. Showing 18 rows at the old spacing took 681 points. Bringing Projects into view shifted the list by 15 points and left only the bottom of Tasks and its count below Dashboard.

[Before the change](../images/visual-10-sidebar-before.png) and [After the change](../images/visual-10-sidebar-after.png)

The sidebar now fits 18 complete rows into that area. It adjusts only the gaps between rows, keeping at least one point between targets. Saved views, group headings and project links participate in the same layout. A fine line separates the scrolling area from the fixed controls when more rows lie beyond an edge. Scrolling by hand still works at arbitrary offsets.

| Window in points | What happened before | First complete row after opening Projects |
| --- | --- | --- |
| 1220 × 860 | Tasks and its badge were cut through the middle | Tasks |
| 735 × 742 | Only a sliver of Review remained | Review |
| 735 × 555 | The Review icon sat against Dashboard | Briefing |

In the 860-point window the dark pixels of the Tasks label went from y139–143 to y149–158. Dashboard stayed at y110–120, Projects at y779–791 and Settings at y823–835.

The check clicks the first visible row at each of those heights. A separate layout check covers every integer viewport from 400 to 1300 points in both row sizes, with 80 synthetic rows. Revealing any full group must fill the available height within one point of rounding.

## Both numbers in project progress need a column

On the standard Projects widget, compare 5 of 7 tasks with 8 of 10. The original labels lined up at the word “done”. The 5 sat seven points to the right of the 8. The widget and the project timeline now share a component that measures the largest task count and gives the completed count and total their own trailing edges. VoiceOver receives one label for the pair.

[Before the change](../images/visual-10-counts-before.png) and [After the change](../images/visual-10-counts-after.png)

Here are the rightmost text pixels measured on a 1× Dashboard at 1110 × 1000. The measurement counts pixels below 68% mean sRGB brightness in each numeral, excluding faint antialiasing.

| Completed and total | Completed before | Completed after | Total after |
| --- | ---: | ---: | ---: |
| 10 of 13 | 1016 | 1012 | 1034 |
| 5 of 7 | 1024 | 1012 | 1034 |
| 8 of 10 | 1017 | 1012 | 1034 |

The narrow sidebar’s disclosure chevrons still occupy x146–153. The wider sidebar’s chevrons still occupy x173–180.

## Verification

The native sidebar and navigation suite passed all 58 checks in light mode and all 58 in dark mode. In a 520-point Settings panel, the check used ⌘F to find Watchlist, turned it off, then restored it and its previous widget through the Off filter. Other checks exercised keyboard search, favorites, layout selection and Undo.

All 80 widget checks passed. I inspected Glance, Standard, Wide, Tall and Large at 1110 × 1000, a mixed Dashboard with horizontal navigation at 1110 × 770, and the empty Dashboard at 610 × 555 and 620 × 620. At 735 × 755, the counts on Before I start, Check the brief, Days together and Blind trials stayed aligned beside long Korean titles.

To repeat the checks from a built checkout, run the following in the project root.

~~~sh
export DAYMARK_DATABASE="$(mktemp -d)/scratch.sqlite"
SKIP_BUILD=1 DAYMARK_LAYOUT=sidebar DAYMARK_RUNS=1 DAYMARK_SIDEBAR_CHECKS=1 DAYMARK_PAGES=projects scripts/preview.sh rail 1220 860
SKIP_BUILD=1 DAYMARK_LAYOUT=sidebar DAYMARK_RUNS=1 DAYMARK_SIDEBAR_CHECKS=1 DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_PAGES=projects scripts/preview.sh dark-rail 735 741
SKIP_BUILD=1 DAYMARK_LAYOUT=sidebar DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_PAGES=projects scripts/preview.sh low 735 555
SKIP_BUILD=1 DAYMARK_LAYOUT=sidebar DAYMARK_LONG=1 DAYMARK_PAGES=projects scripts/preview.sh tall 735 742
SKIP_BUILD=1 DAYMARK_LAYOUT=sidebar DAYMARK_SIZES=standard DAYMARK_RUNS=1 DAYMARK_LONG=1 DAYMARK_PAGES=dashboard scripts/preview.sh counts 1110 1000
SKIP_BUILD=1 DAYMARK_SIZE_CHECKS=1 DAYMARK_RUNS=1 DAYMARK_PAGES=dashboard scripts/preview.sh widget-checks 1220 1000
~~~

The checks send events to offscreen windows. Inactive controls can appear gray. I checked accessibility labels in the source. I did not test VoiceOver speech or a physical trackpad.
