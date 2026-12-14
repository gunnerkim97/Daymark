# Transforms

**Turn a table into a finished column.** Give Daymark one label, pick between any plausible interpretations, then check the whole result. Everything runs locally. You can reuse the rule on a new spreadsheet or turn selected labels into tasks.

## Print workshop badges

Choose **Transforms → Try example**. The first ticket has the same ticket and pickup numbers. Both rules produce `Hana / 007`. Daymark finds another record where the two interpretations differ.

![Two candidate labels for the same participant, each with its contributing fields](images/transform-ambiguity.png)

1. Choose **민서 / 028** to use Pickup. Check the field tags above the resulting column.
2. Try **Edit rule…** to change a part or the punctuation. A single record previews the change. **Apply rule** updates every record.
3. Open any result to inspect all original cells and make a one-time edit. To remove that exception, reopen it and choose **Reset to rule**. Edits stay with their records even if you go back and change the pattern.
4. Choose **Save rule…** or **Save as…** (⌘S). Give it a name such as *Workshop pickup*. A saved rule starts private.

A single example can fit more than one pattern. Daymark prefers a complete record that separates the largest groups of candidates. It asks again if several rules still fit. If the records all agree, choose the exact fields and parts. You can also choose the exact rule at any question. A visible `␣` in this list represents a space.

## Supply your own rows

Open **New input…** (⌥⌘N) or **Choose rows…**. Choose **Paste**, **File** or **Table Lab**. Include a heading row with a distinct name for each column. Select the separator, preview the cells and choose **Use rows**. The example below deliberately includes a missing pickup number, two identical labels and a value that needs spreadsheet review.

```csv
Ticket,Name,Pickup,Studio
007,Hana,007,Bookbinding
014,민서,028,Printmaking
000,🧑🏽‍🎨,901,Letterpress
103,Carina,090,Drawing
104,Ren,,Printmaking
105,June,008,Bookbinding
106,Sam,045,Drawing
107,June,008,Bookbinding
108,+7,101,Printmaking
```

Select an example record. Type `Hana / 007` for record 2 or click cells to append their values. Choose **Find rules** (⌘Return). The header counts as record 1. Quoted line breaks stay inside one logical record.

- The [Table Lab](TableLab.md) menu also offers **Transform all rows…**. This opens the selected version, including rows outside the chart filter. Check the version and row count. The saved table stays unchanged.
- With the installed app, select delimited text and choose **Services → Edit by Example in Daymark** in the source application. Daymark receives only that selection and opens a preview. It never reads your general clipboard automatically. See [Mac integration](Mac.md#capture-a-selection).
- Use UTF-8 text with commas, tabs or semicolons. The desktop limits are 3 MB, 10,000 records of data, 64 columns, 160,000 cells and 32 KB per cell. The combined output is limited to 16 MB.

## Choose the parts

Compose up to four fields, including repeated uses of a column. Add up to 12 spaces or supported punctuation marks before each field and after the last one. A sample may contain up to 320 characters and 2,048 bytes. Daymark keeps only rules built from cell values and punctuation. Add an action such as *Print badge for* when making tasks.

| Input | Example result | Field choices |
| --- | --- | --- |
| `Hana Lee` | `Lee, Hana` | Last word, comma and space, first word |
| `Hana Lee`, `hana@new.example` | `[HL] new.example` | Initials inside brackets, space, after @ |
| `press`, `007` | `PRESS-007` | Uppercase, hyphen, whole value |

**Build by hand…** also supports trimming ends, lowercase and the part before @. The search considers a part when it changes the example. To force uppercase when the first value is already uppercase, use the editor. Words split at whitespace. Initials use the first character of each word. Email parts require a single @ and text without spaces on both sides. A highly repetitive example can exceed the search limit. Use a more distinctive record or choose the fields by hand.

## Review and export

![Source and result columns with separate counts for review items and repeated labels](images/transform-results.png)

**Check** finds missing parts, formula-like prefixes and text that could split across spreadsheet cells. **Repeated** finds every record with an identical result. Repeats are allowed. **Edited** shows one-time changes. Search by result text or record number. Open a row to see all fields and the reason for review.

| Action | Scope |
| --- | --- |
| Copy column | All results in source order as plain text, one per line, without a header |
| Export CSV | All results in one quoted column with a Result heading |
| Export JSON | Every logical record with its number, any value, missing headings, review status and edit and repeat flags |
| Review tasks | Results matching the active filter and search, with flagged records excluded |

Copying and CSV export stay unavailable until all highlighted records are resolved. Daymark checks leading `=`, `+`, `-` and `@`, including full-width variants, even after spaces, quotes and invisible format marks. It also flags tabs, line breaks and control characters. A legitimate value such as `+7` can trigger this check. Export JSON to keep the original value. A missing result has no `value` key. Import CSV as text to preserve leading zeros and review how the receiving spreadsheet interprets the column. [Spreadsheet import considerations](research/transforms.md)

## Turn filtered results into tasks

Choose **Review tasks…**. Optionally add an action and choose an active project. Preview groups of up to 200 titles. Repeated titles and existing matches start unchecked. Choose exactly which tasks to add and confirm the count. New tasks are unplanned. Dates, checkboxes, tags and project shortcuts inside a result remain literal text. Tools with task access can read the new titles.

![A review of prospective badge tasks with two flagged records left out](images/transform-tasks.png)

If a matching task or project changes, refresh before adding the group. The undo notice removes the group together while the new tasks are untouched.

## Reuse and remove rules

The **Edit by example** dashboard widget opens each saved rule directly. You can also use ⌘K to find it. Column order may change. For each missing heading, choose the replacement in the new table. These mappings affect this session only. Choosing **Current** applies a saved rule to the active rows and preserves their one-time edits.

![A saved Pickup heading awaiting a replacement on a new table](images/transform-remap.png)

- **Saved rules** stores names, column names, selected parts, punctuation and sharing choices locally. Use the row menu to rename, revoke access or delete a rule. Daymark checks for changes before saving and undoing edits. Deleted rules disappear from the current workspace. Existing tasks, exported files and earlier backups remain.
- Inputs, examples, results and one-time edits live in memory while you navigate. Replacing the session, using **Clear session…**, disabling Transforms or quitting discards them. Turning off Table Lab also clears input opened from that module. The original table follows its own retention rules.
- **Save backup…** includes saved rules and tool permissions in the SQLite copy. [Workspace JSON](Portability.md) leaves Transform rules unchecked initially. JSON import and selective recovery create private copies of newly imported rules. Existing local records keep their settings. Keep exports and backups in a private location.

## CLI and MCP

The three read-only tools accept no clipboard, path or reference to a stored table. Supply up to 32 KB of delimited text directly. The separator is `comma` by default. You can choose `tab` or `semicolon`. The example record defaults to 2.

```sh
daymarkctl transform infer --json - <<'JSON'
{"data":"Ticket,Name,Pickup\n007,Hana,007\n014,민서,028","example":"Hana / 007"}
JSON
```

If `requiresChoice` is true, review the numbered `rules`. When a distinguishing record exists, `options` associates each output with the rule numbers that produce it. Resubmit the same input with the chosen number. In this example, rule 2 uses Pickup.

```sh
daymarkctl transform infer --json - <<'JSON'
{"data":"Ticket,Name,Pickup\n007,Hana,007\n014,민서,028","example":"Hana / 007","choice":2}
JSON
```

For a saved rule, use its menu to **Share with tools…**. Review the name and column headings before granting access. Take a shared UUID from `transform list`.

```sh
daymarkctl transform list
daymarkctl transform preview --id "$RULE_ID" --separator tab --data $'Pickup\tName\n028\t민서'
```

Use `--limit` and `--offset` to page through lists and preview results. MCP names are `daymark_transform_infer`, `daymark_transform_list` and `daymark_transform_preview`. **Revoke tool access** stops later uses of the saved rule. Hiding Transforms keeps those permissions in place. Clients may retain earlier copies.

See the [design references](research/transforms.md) and [validation notes](audits/transforms.md).
