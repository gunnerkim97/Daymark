# Daymark visual review 8

I checked all 29 feature pages in `5d85b6d`, Dashboard and Settings. I looked for lost selections on a laptop and shifting numbers on a larger display. All records and usage figures were synthetic. All windows stayed offscreen.

## Keep the active row visible

Open a project from the sidebar and shrink the window from 1220 × 1415 to 735 × 555. The selected project used to disappear. Expanding other groups could hide Table Lab too. The sidebar now scrolls just enough to keep the selected row visible through both changes. If you scroll away to browse, folding a group leaves you there.

| Before | After |
| --- | --- |
| ![No active project in view](../images/visual-8-sidebar-before.png) | ![The project with 107 tasks is visible above Settings](../images/visual-8-sidebar-after.png) |

Try **Tasks → Saved views → Quick wins**. Starters and unpinned views highlight Tasks. Pinned views and project filters highlight their own shortcuts. Opening a timeline highlights Projects unless Tasks is off and the shortcut itself opens the timeline.

I compared counts from 2 to 114 with the disclosure arrows, module browser, Manage views and New project. Ten extra points let “Field journal” fit on the compact sidebar.

## Compare values in stable columns

In the original **Share with table tools** test, all four row counts already ended at pixel 410 beside 9.25, 8.25, 7.5 and 6.75. The version comparison still shifted. To reproduce it, pin a mean in **Table Lab** and import another version with different decimal lengths, new groups and removed groups.

| Before | After |
| --- | --- |
| ![The previous value shifts with the next one](../images/visual-8-table-before.png) | ![Before and After form two columns through the whole comparison](../images/visual-8-table-after.png) |

The import preview and the record list keep values under their column headings. Selected measures and numeric filters stay right-aligned even with invalid entries. Other columns use the first 24 records as a sample. Later text can still appear in a numeric column. Codes such as `0001` remain intact. Select a row to inspect its original fields.

- **Tasks** keeps seven start times on the same edge beside estimates from 5m to 24h. Board timer symbols also line up.
- **Projects** keeps deadlines aligned with linked milestones that have two buttons. Progress bars use equal space. **Forecast** separates durations from status tags.
- **Goals** aligns readings, targets and units in the editor, live measures, chart history and check-ins. The **Habits** list and widget align quantities too. On first launch both welcome cards now start at the same height as Projects and Table Lab. The old empty toolbar took 50 points.
- **Agents → Usage** moves long totals to two rows in Activity and Insights. In a 1024-point capture, the last visible pixels for five groups were consistently at 841 for tokens and 991 for estimates.

## Verification

I rendered each page with light and dark appearances, sidebar and horizontal navigation, English and Korean examples, and a fresh workspace. I compared key pages at 735 and 1840 points wide. For secondary panes I checked a sample including the task board, table comparisons, goal editor, forecast and usage.

I used temporary fixtures to stress mixed values. The table comparison used print scores of 12.05, 1234.56789, 1 and 4.5 plus a filtered digital score. I also tried a 22-character negative decimal and a 100,000-unit habit. The measurements above come from the rightmost visible text pixels at 1×.

`make check` passed 24 Rust tests, 584 Swift test methods, the CLI and both MCP revisions. `scripts/check-ui.sh` passed 976 checks, including 13 new checks. They cover numeric alignment in mixed tables, selected shortcuts when Tasks is disabled, and clicks on Settings, the active project and Dashboard after a resize from 1300 to 555 points tall. I rebuilt and repeated the empty Goals and Habits views and the Table Lab import sheet after adjusting their spacing. The import sheet now shows all five sample groups before scrolling.

Render the standard fixtures on macOS from the package root.

~~~sh
DAYMARK_RUNS=1 scripts/preview.sh desktop 1220 890
DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal scripts/preview.sh small 610 555
DAYMARK_LAYOUT=sidebar DAYMARK_LONG=1 DAYMARK_PAGES=projects,tasks,taskBoard,forecastWeek,tableImport,tableShare,goalEdit,usage scripts/preview.sh columns 735 898
DAYMARK_EMPTY=1 scripts/preview.sh compact 620 620
~~~

This review predates the Memory page. Long names and units can still shorten on small cards. I did not test VoiceOver speech, foreground app behavior, live calendar access or real model connections.
