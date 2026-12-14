# Transforms validation

14 December 2026. Tested with synthetic UTF-8 tables and temporary local databases in an isolated Swift package.

## End-to-end checks

- The first workshop label fits Ticket and Pickup equally well. The chooser selected record 3. Clicking **민서 / 028** preserved the zero and chose Pickup. Going back reopened the same question. Switching to Ticket retained one-time exceptions on the same rows.
- In a nine-record table, a missing value and a formula-like prefix blocked Copy column and CSV. Two repeated labels appeared under a separate filter. Editing the two flagged results enabled plain-text copying. The test compared every copied value on a dedicated pasteboard, reopened the exported CSV and checked the source was unchanged.
- The task preview left out the two flagged records and started one repeated title unchecked. Return left creation pending. A click created six unplanned tasks. A separate connection read the exact titles. Undo removed the group. An independent core test edited a task before Undo and checked the entire group remained.
- Widget clicks at 234, 300, 530 and 950 points opened the exact first and second rules. Both empty actions, the sidebar link and migration of an older widget order were exercised. A Mac Service handoff used a private pasteboard in the test process. The installed OS Services menu was outside this check.
- Missing headings and a Table Lab version deleted after preview both prevented replacement. Turning off Table Lab discarded its input. Disabling Transforms blocked new selections and canceled active work. Reopening the same SQLite database restored saved rules and left temporary input empty.
- The command client and both MCP revisions compared the same inference and preview responses. A shared rule became inaccessible on the next request in an existing connection after revocation. Tests imported forged JSON and selectively recovered SQLite rules to verify that newly added rules always start private.

The build passed 499 core tests in Asia/Seoul and America/New_York. The CLI and MCP integration suite passed. The targeted native run exercised 38 assertions including the sidebar click. It used invisible windows and synthetic keyboard and mouse events.

## Visual inspection

The first narrow input preview clipped a fourth heading. Paging by four columns keeps the heading, data and missing-column controls together. In the first compact ambiguity view, stacked field tags pushed the second choice below the fold. The example and rule count now share a row when space permits. Result choices place short field tags next to each answer and wrap longer combinations. At 610 × 555 the two answers and the link to choose exact fields fit on screen.

![Compact dark horizontal ambiguity view](../images/transform-compact.png)

The sample was also rendered at 1220 × 900, 735 × 620 with a forced sidebar and 610 × 555 with no data. Longer Korean rule names truncate within their own controls. Full names are available on hover. In a 35-column fixture the distinguishing fields occur after 32 irrelevant columns. The chooser brings the three contributing fields into view first.

## Search stress check

Each synthetic column had a unique heading. Every input value contained the same eighteen capital A characters until the final record, where each column had its own value. The example copied one complete value. A repeated one-letter initial initially exhausted the search budget. Caching only impossible suffixes preserved all valid choices and reached the last record.

| Columns | Data records | Parse | Infer | Build results | Distinguishing record |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 2 | 10,000 | 38 ms | 39 ms | 30 ms | 10,001 |
| 16 | 10,000 | 228 ms | 244 ms | 30 ms | 10,001 |
| 64 | 2,500 | 221 ms | 238 ms | 7 ms | 2,501 |

Single debug runs used a monotonic clock around the TableSource, TransformInference and TransformResult initializers. They exclude file selection, SQLite access and screen drawing. Timings vary by machine. Regression tests check the 64 matching rules and final-record selection independently.

## Reproduce

```sh
make check
scripts/check-ui.sh
DAYMARK_PAGES=transformIntro,transformInput,transforms,transformWarning,transformTasks,transformMap,transformMini scripts/preview.sh labels 1220 900
DAYMARK_LAYOUT=horizontal DAYMARK_LONG=1 DAYMARK_DARK=1 DAYMARK_PAGES=transforms,transformColumns,transformIdentical,transformUse scripts/preview.sh labels-dark 610 555
DAYMARK_LAYOUT=sidebar DAYMARK_LONG=1 DAYMARK_PAGES=transformInput,transformWarning scripts/preview.sh labels-side 735 620
DAYMARK_EMPTY=1 DAYMARK_PAGES=transforms,transformMini scripts/preview.sh labels-empty 610 555
```

[Try the example and the nine-record review table](../Transforms.md)
