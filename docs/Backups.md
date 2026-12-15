# Back up Daymark or move to another Mac

Open **Settings → Data & tools → Backup & transfer** or press **⌘K** and search for **backup**. Daymark keeps your workspace on this Mac. Changing a model account leaves those records in place. Losing access to the Mac or its user account can still put them out of reach. Before a move, keep a copy in a private location you will be able to access later.

## A five-step move

Choose **Transfer checklist** to follow these steps in the app. **Copy steps** puts the instructions on the clipboard without workspace records. Checklist marks last while the settings panel stays open.

1. Finish a running timer. Review unresolved edits in [Sync devices](DeviceSync.md#choose-between-edits) and keep any alternate text you need. Choose **Save backup…** and use a new filename on a private drive. This creates a SQLite copy of your current records and checks it.
2. Choose **Export JSON…**. Select the categories you want, then resolve any missing links you can. Save the Workspace JSON and choose **Verify file** beside the export result. Copy the SHA-256 from the report.
3. Move the JSON privately. On the new Mac, choose **Verify file…**, open the transferred file, and choose **Compare…**. Paste the checksum from the original Mac. If the values differ, check which file was moved and make a fresh copy.
4. Choose **Review import…**. Check conflicts, related records and reminders. Only the final **Import** adds records. Existing records keep their local versions.
5. Review calendars, notifications, agent connections and routines on the new Mac. Check your work before retiring the old account or drive.

![A verified SQLite file and the records recovered in an isolated workspace](images/backup-verification.png)

## Which file do I need?

Open **What travels?** and select each format to see the differences.

| Choice | What it contains | What Daymark can bring back |
| --- | --- | --- |
| **Workspace JSON** | Selected projects, tasks, notes, research, reflections, completed focus sessions, task views, templates, agent playbooks, working hours, authored briefings, [task bookmarks](Handoff.md), [habits](Habits.md), [goals](Goals.md), [canvases](Canvas.md) [Run of show](RunOfShow.md), [Rehearsal](Rehearsal.md), [Listening](Listening.md) and [people](People.md) | New records in the categories you select. Disabled modules, Listening, Rehearsal and People start unchecked for export. |
| **Save backup…** | All database records, including disabled modules, dashboard settings, agent profiles, history, routines, reading activity, usage imports, agent proposals, audio references, captions, caption permissions, [worker questions](Questions.md), [Table Lab data](TableLab.md), [desk addresses and bookmarks](Desks.md) and [proof images](Proofs.md) | **Recover…** can add missing records in the portable categories above. Local connections, jobs and preferences stay in the file. The app does not replace the live database. |
| **Outside both files** | Keychain secrets, sync pairing and delivery history, unresolved alternate versions, CLI sign-ins, live calendar events, permissions, installed helpers, original audio and local model files | Configure services and pair trusted devices again on the new Mac. |

[Plan B](PlanB.md) comparisons and reservation links stay in full backups. Workspace JSON and selective recovery omit them. Tasks booked from a comparison follow the ordinary Tasks export selection.

[Diary](Diary.md) entries require their own selection for Workspace JSON export. The bulk selection leaves that choice alone. Full backups contain saved entries and unpublished diary drafts. Selective recovery can bring back saved entries only. Finish drafts before moving to another Mac.

Keep the original audio and WebVTT files separately. After importing Listening, choose **Recording → Relink audio** and **Add captions**.

These files are unencrypted. Text entered into notes, prompts or tasks can include sensitive details. Keep the full backup private. Daymark makes no upload and performs no recurring file access. A sync service may separately transmit files placed in a folder it manages.

[Private drafts](PrivateDrafts.md) holds the original text and restoration values in the current window. Neither backup format can restore them. A full SQLite backup includes any masked agent runs.

For linked Markdown copies, spreadsheets, or the full import rules, see [Move and recover Daymark data](Portability.md).

A full backup keeps [Return windows](ReturnWindows.md), their timing rules, readiness marks and tool sharing choices. A portable task export or task recovery retains ordinary visits without their pairing.

## What verification covers

- **Save backup…** creates a consistent database copy in a private staging folder. Daymark removes the device’s sync tables and triggers from the copy, runs SQLite’s integrity check and compares the saved bytes with the staged file using SHA-256. Existing backup names are protected.
- **Verify file…** accepts a trusted Daymark SQLite backup or Workspace JSON. Daymark reads the selected bytes, validates portable records and tries to restore them in a new, temporary workspace. It reads the records back, checks category counts and removes the test workspace. Credentials, agent runs and routines never enter that workspace.
- **Test restore** counts records recovered in the empty workspace. Your actual import may add fewer if it finds existing IDs or conflicts. The report flags unresolved references and skipped records. A file can be structurally readable and contain no portable records.
- **Compare…** accepts a complete SHA-256 checksum, including upper-case letters or spaces between groups. The comparison stays on this Mac. While it is open, only a matching checksum enables import review. **Clear comparison** discards the pasted text. A match checks the bytes. It cannot identify who created the file.
- **Review import…** reads the file again and checks the exact checksum you verified. A changed file needs a new check. Review then compares records with your own workspace and asks before writing.

Selective recovery accepts up to 50,000 portable records per file, with a 64 MiB file limit. A larger database can still be saved and checked for integrity. Daymark can recheck an oversized copy by matching it against the latest receipt on this Mac. Use separate Workspace JSON exports by category when a single file is too large.

## Has my work changed since the backup?

Select **Last verified backup** to see categories changed since the last explicit full backup check. The comparison includes changes made by other clients, deleted records and edits that leave the count unchanged. Counts are database rows. They can include local-only data, such as a running timer.

A private receipt beside the workspace stores the verification time, byte size, checksum, category counts and category hashes. It contains no file paths, titles, raw record IDs or note contents. Checking an old file, exporting JSON or importing records leaves this receipt alone. A failed recovery trial also preserves the prior receipt. A large backup that exceeds the file-size limit is labeled **Database check only**.

The receipt records what happened at the last check. It can still be visible after you move or delete the file. Choose **Verify file…** whenever you need to confirm an actual copy.

## Check for changes from an agent

Run `daymarkctl workspace backup` or use the read-only `daymark_workspace_backup` MCP tool. It accepts no arguments. The `receipt` value is `absent`, `databaseOnly` or `tested`. The tool covers tasks, projects, notes, research, focus, saved task views and routines. When a receipt exists, `changedCategories` lists changes within this set. The tested-record total and every other category stay in the native inventory, including private or previously removed records. An empty change list applies only to the listed categories. Category counts describe database rows, so an importable category can include rows that are skipped in recovery.

The report omits record names, IDs, paths and checksums. It always returns `fileRechecked: false`. Use **Verify file…** in the Mac app to test the actual file.

See the [design and verification notes](research/backup-transfer.md) for implementation decisions and test boundaries.
