# Daymark visual review 9

I tried Daymark as a writer with an empty workspace and as a returning planner with long Korean and English titles. I checked Dashboard, Settings and all 36 feature pages in tree `8a17b82`. All records were synthetic. Measurements refer to visible text pixels at 1×.

## A taller window broke the sidebar

Force sidebar navigation at 735 points wide. Increasing the height from 741 to 742 left the final “k” on its own line. This persisted up to 1009 points wide. At 735 × 755, the top of the Dashboard selection moved from y112 to y98 after the fix.

| Before | After |
| --- | --- |
| ![The last letter of Daymark wraps onto a separate line](../images/visual-9-sidebar-before.png) | ![Daymark fits one line and lines up with Dashboard](../images/visual-9-sidebar-after.png) |

The wordmark moved from x60 to x52, matching Dashboard. Its vertical extent changed from y51–84 to y54–70. In the compact sidebar I gave a saved view a name ending in 114. A shaded label now separates the actual count from the name. Counts of 2 and 114 end at x151–152 for saved views and projects. Warning icons, disclosure controls and the Add button share a center at x150.

## The missing test case was a singular unit

Table Lab’s original four groups each had four rows. I grouped a second reader survey by story and averaged scores across groups of 1, 3, 14 and 2. In **Share with table tools**, the shorter word “row” shifted the first count seven points right.

| Before | After |
| --- | --- |
| ![The digit 1 is offset beside the other group counts](../images/visual-9-table-before.png) | ![The four counts and the four scores occupy separate numeric columns](../images/visual-9-table-after.png) |

The unit has its own width now. The singular number moved from x381 to x374 beside the 3 at x373. Scores still end at x470–471. The same treatment covers Workshop routes, actions and tasks, plus Paper return receipts. In Workshop, the 1 in “1 route” moved from x978 to x972 beside the 3 at x971.

In **Agents** at 520 points of content width, I linked 1, 12 and 114 runs to three tasks. The **Status** buttons started at x408, x394 and x388. Reserving the width of the largest count puts every button at x384. Digits end at x469–470. The count and unit form one accessibility label.

## Find a starting point

- **Dashboard** offers a [layout preview](../WidgetSizes.md#save-your-arrangement) using the board’s placement rules at one to four columns. **Read and write** now includes Writing room with a new manuscript action for a first-time writer.
- **Modules** skipped Focus when I searched for “task” and pressed Down and Return. Search and Favorites now show one list. Moving a favorite keeps it selected.
- **Edit widgets** finds a pin or a second view like **Briefing history**. **Locate** reveals its position in the full list. With Tasks and Library off, blocked views now identify the missing modules. **Settings → Modules** keeps search and the On and Off filters above the scrolling cards.

## Verification

I inspected the task board, worker status and usage at 610 points. I also checked Decision updates, Diary, both sidebar widths, horizontal navigation and the writing layout at each column count.

| Surface | Window width | Rightmost visible pixels |
| --- | ---: | --- |
| Dispatch | 735 | Arrive 534–535, Visit 612, Leave 675–676 |
| Watchlist | 735 | Versions 581–582, Pending 660 |
| Memory | 735 | Needs attention 677–678 |
| File claims | 1220 | Held 1045–1047, Requested 1143–1144, including dashes |

~~~sh
DAYMARK_EMPTY=1 DAYMARK_SIZES='Read and write' DAYMARK_PAGES=dashboard scripts/preview.sh writer 1220 832
DAYMARK_LONG=1 DAYMARK_DARK=1 DAYMARK_LAYOUT=sidebar DAYMARK_PAGES=dashboard,watchlist,dispatch scripts/preview.sh narrow 735 755
scripts/check-ui.sh
~~~

The mixed survey and run groups used extra temporary fixtures. Native checks sent clicks and keys directly to invisible windows. Inactive system controls can appear gray. I reviewed accessibility labels in code and did not test VoiceOver speech.
