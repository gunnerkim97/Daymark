# Move and recover Daymark data

Open **Settings → Data & tools**. Use **Workspace JSON** to move your work to another Mac. Choose **Tasks CSV** for a spreadsheet or a list from another planner. To recover deleted content from a Daymark SQLite file, choose **Recover…**.

| Format | What travels |
| --- | --- |
| Workspace JSON | Projects, tasks and checklists, notes, reflections, completed focus sessions and research questions. Includes IDs, source links, reviewed sources, highlights and synthesis links. |
| Tasks CSV | Tasks, checklists, tags, project names and IDs. Missing projects can be recreated with default settings. Use JSON to retain project details, colors and archive status. |
| SQLite backup | **Save backup…** copies the entire database, including preferences, agent history and routines. **Recover…** reads only the same six content types as JSON. Use a complete backup you trust. |

Daymark processes these files locally. Exports and backups are readable without a password. Store them in a private folder. Notes can contain personal text, saved responses and routine summaries. Check the contents before sharing. Keychain credentials stay on the Mac. Imports skip agent profiles, run history, executable settings, routines and unfinished timers.

## Review an import

1. Choose **Import…** or **Recover…**, select a file, then choose **Preview**. No records have been added yet.
2. Check the counts. **New** records can be added. **Identical** records are skipped. **Conflicts** keep your local version, including a reflection already saved for the same day.
3. Select the types to bring in. Keep related records together where possible. A task imported without its project retains the project ID. Importing the project later reconnects it.
4. Choose **Import** to add the selected records. Daymark first saves a complete SQLite backup in the `Backups` folder beside your working database. Choose **Show in Finder** after the import to locate it.

The import runs in one transaction. If the backup or an insert fails, your existing records stay unchanged. If another window or tool changes the workspace after preview, reopen the import to refresh the counts. Repeat imports preserve local edits. Recovery only adds missing records and cannot undo an edit or remove existing records.

Always create SQLite copies with **Save backup…**. Copying an open database in Finder can miss recent changes. Daymark reads a private temporary copy of the selected backup, checks its schema and leaves the selected file untouched.

## Bring in a task list

Save this example as UTF-8 text with a `.csv` extension. Only the title column is required.

```csv
title,project,day,time,duration,deadline,priority,notes,tags,checklist,status
"Review maps, choose a route",Travel,2027-03-12,09:30,45m,2027-03-15,high,"Ask ""Which station?""","train,Seoul","[x] Read map | [ ] Book tickets",open
서문 검토,편집,2027-03-13,,1h,,medium,첫 장 읽기,원고,,완료
```

Use a comma between fields. Wrap fields containing commas, line breaks or quotes in double quotes. Double any quotes inside a quoted field. Column order and capitalization are flexible. The preview lists ignored columns. Rename a column if it contains data you want to keep.

| Field | Accepted values and common aliases |
| --- | --- |
| `title` | `task`, `name`, `summary`, `제목`, `작업` |
| `project` | `project name` or `프로젝트`. A unique name matches an existing project regardless of capitalization. Include `project_id` if two projects share a name. |
| `day`, `deadline` | Use `YYYY-MM-DD`. `date` and `날짜` set the scheduled day. `due date` and `마감일` set the deadline. |
| `time` | Local 24-hour time such as `09:30`. Requires a day. Accepts `start time` and `시간`. |
| `duration_minutes` | 1 to 1,440 minutes, default 30. `duration`, `minutes` and `estimate` also accept `45m` or `2h`. |
| `priority` | `0` through `3` for none through high. Also accepts `low`, `medium`, `high` and `P1` through `P4` with P1 highest. |
| `notes`, `tags` | `description` or `메모` for notes. `labels` or `태그` for comma-separated tags. |
| `steps` | `checklist` or `subtasks`. Separate steps with a vertical bar or line break. Prefix a finished step with `[x]`. |
| `completed` | `done`, `status` or `완료`. Use `yes` or `no`, `done` or `open`, `완료` or `미완료`. |
| `repeat`, `reminder_minutes` | `never`, `daily`, `weekdays`, `weekly`, `monthly` or `yearly`. Reminder offsets range from 0 to 10,080 minutes. |

Keep the UUIDs in `id`, `project_id` and `next_id` when moving Daymark tasks. If another planner uses numeric IDs, rename its ID column to `external_id` to ignore it. Daymark assigns stable IDs based on the mapped fields and occurrence number when `id` is missing. Importing an unchanged list again skips matching rows. Editing a row without an ID can create a new task.

Daymark exports `tags` and `steps` as JSON arrays so punctuation and step IDs survive a round trip. Keep the `daymark_csv` column on exported files. It identifies version 1 and lets Daymark undo its spreadsheet escaping. Daymark quotes every field and prefixes formula-like cells with an apostrophe. Spreadsheet software can change escaping when it saves a file. Review unfamiliar data as plain text and see [OWASP’s guidance on CSV injection](https://owasp.org/www-community/attacks/CSV_Injection).

## Dates and limits

Scheduled days, deadlines and reflection dates stay on the same calendar day across time zones. A scheduled 09:30 stays at 09:30 local time. Creation, completion and focus timestamps are instants. Use whole-second ISO 8601 with a zone, such as `2027-03-12T00:30:00Z`, in `created_at` and `completed_at`.

Workspace JSON uses `format` set to `daymark.workspace` and `version` set to `1`. Import files can contain up to 50,000 records and 64 MiB. CSV supports up to 100 columns and 8 MiB per cell. Daymark checks the whole file before preview. Correct any invalid fields or duplicate IDs and try again. For larger workspaces, **Save backup…** still creates a full database copy. The same import limits apply to selective recovery.
