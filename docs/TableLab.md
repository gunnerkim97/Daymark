# Table Lab

Turn a small spreadsheet into a question you can revisit. Select a bar to see the exact records used for that group. Select it again to return to all contributing rows.

![A survey grouped by story, with four rows behind the selected mean](images/table-lab.png)

## Try it with five responses

Choose **Import table → Paste**. Name the table, set **Comma** as the separator and paste this example.

```csv
ID,Story,Score,Edition
0012,The river path,8,Print
0013,The river path,9,Print
0014,Island letters,7,Print
0015,Island letters,,Print
0016,Island letters,10,Digital
```

1. Choose **Preview**. Check the columns and import the table.
2. Group by **Story**, keep **Exact text** and switch from **Count rows** to **Mean**. Select **Score** as the measure. Choose **Filter**, then **Edition**, **is** and **Print**.
3. Select **The river path**. Its mean is 8.5 from two rows. Click a record number to inspect the original fields. **Excluded** explains why record 5 has no score. **Filtered out** shows the digital edition.
4. Choose **Pin finding** to keep this question, selection and source version. A separate checkbox saves a snapshot in Library with its source digest and contributing record numbers. Tools with permission to read notes can read that snapshot.
5. Use **Add version** with the same columns in any order. Review the changed values before adding the file. Open **Findings** to revisit the earlier source and compare the question with the latest version.

![A pinned snapshot with a link to its earlier source](images/table-finding.png)

The dashboard displays a saved finding and up to four group values. Its title and bars reopen the saved question and version. The table menu also offers new imports. Use **⌘K** to find a table or finding by title.

With [Transforms](Transforms.md) enabled, choose **Transform all rows…** in the table menu. Check the version and record count. The entire saved version opens for review, including rows outside the current filter. Changes to the new result column leave Table Lab untouched.

## Reading the numbers

- Import a UTF-8 CSV, tab-separated file or semicolon-separated file. Use distinct short headings. The preview accepts up to 3 MB, 10,000 data records, 64 columns, 160,000 cells and 32 KB per cell. Formulas stay as text.
- Record numbers count nonempty logical CSV records. The header is record 1. Quoted line breaks stay in a single record. Empty physical lines are skipped.
- Exact text grouping preserves case and leading zeros. Day, month and year grouping require YYYY-MM-DD dates. Invalid dates and blank group values appear under **Excluded**.
- For sum, mean, minimum and maximum, choose a point or comma as the decimal mark. Use a plain signed number with up to 12 digits before the mark and eight after it. Leave out currency symbols, thousands separators and exponents. Means are rounded to eight fractional places.
- One filter can compare text, find blanks or check a numeric threshold. **Contains** ignores case. **Is** uses exact text. An invalid numeric comparison is excluded. Each row is counted once.
- **Used** follows the selected bar. **Excluded** and **Filtered out** cover the complete question. The chart includes zero in its range. Numerical groups sort by result and dates sort chronologically.

## Share a finding

Open a finding, then choose **Share with table tools…** in its own menu. Review the summary, including group labels, which can identify people. Approving it lets clients with Table Lab read access call `daymarkctl table list` and `daymarkctl table show --id FINDING_ID`, or the equivalent `daymark_table_list` and `daymark_table_show` MCP tools. Values are returned as decimal strings.

These tools cannot read source rows, hidden columns or the filter text. The selection applies only to that saved summary. **Revoke table tool access** stops later reads. Anyone who already copied the data can retain their copy. Hiding the module leaves tool permissions unchanged.

## Keeping or removing data

A table holds up to 20 versions and 100 findings. The workspace stores every imported cell locally. **Save backup** includes the data in the unencrypted SQLite file. Tables and findings stay out of Workspace JSON and selective recovery. Library snapshots follow the Library transfer rules.

Removing a finding revokes its table access and leaves Library notes in place. Deleting the table also removes its source records from the active workspace. Original files, earlier backups and notes remain. Deletion cannot be undone.

[Design and source references](research/tables.md)
