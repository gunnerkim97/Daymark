# Bilingual figures

Open **Bilingual figures** or choose **Compare figures** in the command palette. Paste a Korean original and an English draft side by side. The two languages can also switch places. Daymark proposes a correspondence in reading order, marks each occurrence separately and shows the arithmetic. You decide whether the clauses mean the same thing. No model is involved.

## Check a print order

Use **⌥⌘1** and **⌥⌘2** to focus the original and draft fields. On the empty page choose **Try print order** and then **Compare**. The sample stays in memory unless you choose **Save**. In a workspace with saved reviews, use **New comparison** and try these lines.

| Original | Draft | What to check |
| --- | --- | --- |
| 초판 2만 5천 부 | First printing 2,500 copies | The draft is short by 22,500 copies. |
| 재판 3,000부 | Reprint 3,000 copies | Both count 3,000 copies. Check that these are the reprint. |
| 선반 너비 80 cm | Shelf width 800 mm | Both measure 800 mm. Check that both refer to width. |

1. Open **Count units…**. For this order choose **부 = copies**, then **Apply units**. Before you choose, the Korean and English counts need a manual decision. A choice applies to this review only.
2. Select the first row. The original means 2 × 10,000 + 5 × 1,000 = 25,000. The bars start at zero. Read the labeled values for the exact comparison.
3. Choose **Edit figure…** and replace `2,500 copies` with `25,000 copies`. **Replace and recheck** changes this occurrence. The reprint stays at 3,000. Confirm the corrected pair after reading both lines.
4. Check each remaining row. **⌥⌘↓** and **⌥⌘↑** move through the current filter. **⌘Return** starts reviewing, confirms an equal pair, opens a manual check or reopens a decision, depending on the current screen.
5. Choose **Save** or press **⌘S** to keep the comparison. To begin the next order, use **Comparison options → Reuse unit choices…**. This opens blank passages with the same count choices and no decisions.

## When the order changes

Pairings start with the first figure in each passage, then the second, and so on. This can reveal a swap even when both passages contain exactly the same quantities. It can also propose mismatches when a paragraph moves. Use one fact per line to make edits easier to check.

- Use **Pairing → Match occurrences…**. Select a clause containing one underlined quantity in each passage, or use the arrows beside each label. **⌥⌘←** and **⌥⌘→** move in the original. Add **⇧** to move in the draft. Select **Use this pair** to pin the correspondence. Remaining suggestions follow reading order.
- A pinned pair cannot displace an earlier decision. Reopen a checked pair first. Use **Separate both figures** to leave either side unpaired, then choose its counterpart. **Return to reading order** releases an unchecked mapping.
- **Unpaired** groups occurrences with no counterpart. A missing figure is never counted as zero or equal. If a difference or omission is intentional, add a note explaining the decision. The arithmetic remains visible. Reopening a manual decision clears its note after confirmation. **Checked** includes both confirmed pairs and decisions with notes.
- **Edit passages** changes either text. Editing a line reopens its decisions and removes its old notes. Unique lines with exactly the same bytes can keep their decisions even when moved. Ambiguous repeated lines reopen after a change on that side. Adding a possible counterpart reopens a previously unpaired check.
- If another window changes the saved version, **Save a copy…** keeps your work under another name. Remove a saved review through **Comparison options → Remove review…**.

## Select a saved excerpt

**Excerpt…** opens a local selector for one side. Choose a saved [Writing room](Writing.md) section or an eligible completed [task answer](Comparison.md), select text with the mouse or Shift and the arrow keys, then review the selected passage. **Replace original** or **Replace draft** copies only that selection into the field. Repeat for the other side if needed. The source stays unchanged. The selection is checked again against its current version and module permissions before copying.

Only available sections and ordinary task answers are offered. A private task tag, a source exclusion or a recognizable credential can hide a choice. Answers with attached notes, parent conversations, masked content or reviewed Memory context are omitted. Task answers have a 2,500-character selection limit. These checks cannot identify all sensitive text. Review what you choose to keep.

## What the arithmetic covers

| Notation | Handling |
| --- | --- |
| Whole numbers | Plain ASCII digits with optional three-digit comma groups. Zero is a quantity. Leading zeroes need a manual check. |
| Multipliers | Explicit descending Korean groups 억, 만 and 천, with an optional smaller remainder. A single English multiplier can be thousand, million or billion. |
| Length | mm, cm, m and km convert to whole millimetres. |
| Weight | g and kg convert to whole grams. |
| Counts | 부 and copies, 장 and sheets, 쪽 and pages, 개 and pieces, 명 and people. Select the applicable equivalences for this review. Singular English forms are supported. |
| Limits | Arithmetic uses unsigned integers up to 18,446,744,073,709,551,615. A value that overflows during parsing, multiplication, addition or conversion needs a manual check. |

Keep passages under 12,000 UTF-16 units, 40,000 UTF-8 bytes and 160 detected figures each. A line break separates facts. Highlighted ranges refer to the original Unicode text, including decomposed Korean. Changing a character’s underlying bytes reopens the line even if it looks the same.

Review dates, ranges, rates, estimates, signs, fractions, decimals, ambiguous separators, combined units and unfamiliar notation yourself. An explicit date or range stays together as a manual check. Other unsupported expressions can produce multiple marked parts. A number written entirely as words can go undetected. Do not rely on this check to interpret qualifiers, translate sentences or establish that an amount is true.

## Dashboard and privacy

Both [dashboard views](WidgetStyles.md) offer Glance, Standard, Wide, Tall and Large. **Bilingual figures** shows saved reviews and separate counts. Select a count to open its filter. **Figure queue** opens a specific pending occurrence. An old link to a changed review takes you back to its current list. The **Check a draft** layout includes this module. Removing a widget leaves its page available.

**Save** keeps both entire passages, the title, count choices, explicit pairings and notes in the local SQLite workspace. Any selected excerpt becomes an independent copy. Editing or deleting its source later does not remove it from the saved review. Remove the review itself to delete the saved copy. Turning off the module hides entry points and clears unsaved work. Saved reviews reappear when enabled again.

The passages, review notes and review counts have no CLI, MCP, Memory or agent feed. They are omitted from [Workspace JSON and selective recovery](Portability.md). A full [SQLite backup](Backups.md) includes saved reviews and is unencrypted. Protect that file. Removing a review does not erase earlier backups. To inspect an earlier saved review, use a private copy of the complete database in an isolated workspace.

## Reproduce the checks

Use a debug build with synthetic data only.

```sh
JOBS=2 scripts/benchmark-figures.sh
JOBS=2 scripts/check-figures.sh
DAYMARK_PAGES=figures,figuresDetail,figuresReader,figuresPair,figuresCorrect SKIP_BUILD=1 scripts/preview.sh figures-desktop 1220 832
DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=figures,figuresDetail,figuresReader,figuresNew SKIP_BUILD=1 scripts/preview.sh figures-dark 610 555
DAYMARK_EMPTY=1 DAYMARK_PAGES=figures,figuresGlance,figuresStandard SKIP_BUILD=1 scripts/preview.sh figures-empty 620 620
```

The [fixture script](../scripts/FigureStudy.swift) runs predetermined examples in memory. It compares reading-order checks with a simple baseline that sorts the same normalized amounts before comparing. Neither measure tests translation quality or estimates human performance.

### Synthetic results

All 38 passage pairs reached their expected state. None received an automatic confirmation.

| Input | Pairs | Result |
| --- | ---: | --- |
| Equal amounts, including conversions and repeated values | 10 | No numeric discrepancy |
| Changed digits, count or scale | 7 | Different |
| Amounts swapped between facts | 3 | Different, with other occurrences to inspect |
| Missing or extra occurrences | 3 | Unpaired |
| Incompatible dimensions or count nouns | 2 | Other units |
| Count translation awaiting approval | 1 | Check unit |
| Dates, ranges, ambiguous notation and other unsupported forms | 12 | Manual |

Among the 25 cases with comparable quantities or missing occurrences, reading order flagged all 15 planted changes. Comparing the sorted normalized amounts flagged 12. Sorting missed all three swaps. Both checks left the ten controls unchanged. Two additional probes show why the writer still makes the decision. Reordering two accurate sentences triggered two warnings until the corresponding lines were paired. Replacing “width” with “height” kept the numeric amounts equal. The detector could not identify that change of meaning. Every pair stayed open for review.

A separate stress case uses 160 identical measurements on each side, converted from centimetres to millimetres. On one development Mac with a debug core, constructing a review took a median of 30.71 ms across seven runs. This measures comparison alone, excluding the interface and database. Timing varies by machine and system load.
