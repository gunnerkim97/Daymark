# Move and recover Daymark data

Open **Settings → Data & tools**. For a move between Macs, follow the [backup and transfer checklist](Backups.md). Use **Workspace JSON** to move your work to another Mac. Choose **Project folder** to keep readable copies of your work outside Daymark. Choose **Tasks CSV** for a spreadsheet or a list from another planner. To recover deleted content from a Daymark SQLite file, choose **Recover…**.

| Format | What travels |
| --- | --- |
| Workspace JSON | Projects, tasks, notes, reflections, finished focus sessions, research, saved views, task templates, agent playbooks, working hours, daily briefings, task bookmarks, [habits](Habits.md), [goals](Goals.md), [listening clips](Listening.md) and [people](People.md). Choose which categories to include. |
| Project folder | A Markdown index and one file per selected project. Choose whether to include completed work, task notes and linked Library notes. |
| Tasks CSV | All tasks, their notes, checklists, tags, project names and IDs. When Projects is off, the names stay hidden and the IDs travel with the tasks. Missing projects can be recreated with default settings. Use JSON to retain project details, colors and archive status. |
| SQLite backup | **Save backup…** copies current workspace records, including preferences, local links to agent runs, agent history and routines. Sync metadata and unresolved alternate versions stay on the original device. **Recover…** can read the same categories as Workspace JSON. Use a complete backup you trust. |

If you use [Sync devices](DeviceSync.md), review conflicting versions before making a backup. A restored record in an enabled category can travel to other paired devices. Pause sync before importing if you want to review the result locally first.

[Bilingual figures](BilingualFigures.md) keeps comparison text and review notes in the full SQLite backup only. Transfer that backup privately if you need to keep those passages.

Daymark processes these files locally. Exports and backups are readable without a password. Store them in a private folder. Notes can contain personal text, saved responses and routine summaries. Check the contents before sharing. Keychain credentials stay on the Mac. Imports skip agent profiles, run history, executable settings, routines and unfinished timers.

## Export a workspace

1. In **Workspace JSON**, choose **Export…**. The sheet shows how many records were present in each category when you opened it. Later edits stay on this Mac until your next export.
2. Keep the categories you want to transfer. A module that is off starts unchecked. You can choose its records without turning the module on.
3. If links need related records, choose **Details**. For example, a saved project view needs its project, and a briefing needs the tasks it names. **Include related categories** selects the missing categories that are available. Review the warning again if those categories have links of their own.
4. Click **Choose location…** and save the JSON in a private folder. On the other Mac use **Import…** in the same row.

Workspace JSON preserves checklist steps, dependency links, custom repeats, milestones, meeting notes, decision history, source references, research highlights, task filters, template offsets, planned breaks and working-hours exceptions. A briefing includes its date, intention and ordered task IDs. Goals include manual readings, outlooks and private check-in notes. Also transfer the projects and habits you use as measures. Habits include targets by date, skips and manual check-ins. Add tasks and finished focus sessions to reproduce automatic totals. [Task bookmarks](Handoff.md) include the next action, the chosen step and references to notes or questions. An unresolved task remains marked missing until it is restored. Reviewed alerts and links to agent runs stay local. A day with only reviewed alerts has no authored briefing to export. Dashboard arrangements, connection profiles, model usage, hooks, running timers and automation jobs stay out of the portable file.

Select **Transform rules** to include saved [Transforms](Transforms.md) patterns and column names. This category starts unchecked. Newly imported rules are private, including those recovered from SQLite. Temporary inputs and one-time edits stay out of the workspace.

The export picker leaves [Rehearsal](Rehearsal.md) unchecked. Including it copies questions, answers, saved passages, proposals and ratings. Include Notes to keep the live sources.

[Writing room](Writing.md) leaves Manuscripts unchecked by default. Choosing it transfers all current drafts and pinned excerpts, even unused ones. Include Notes for live citation checks. Version history, invitations and suggested rewrites remain in the SQLite backup only.

[Run of show](RunOfShow.md) includes running orders, drafts and previous performances with their speakers and cue notes. The active clock stays out of portable exports and selective recovery.

The [Listening](Listening.md#local-files-backup-and-removal) export starts unchecked. It includes recording titles, durations, file match codes, clips, notes and saved quotes. Keep audio and caption files separately. Full SQLite backups include local paths, waveform data, transcripts and active caption permissions.

The export picker leaves People unchecked by default. Including People copies private context, conversation notes, check-in dates, commitments and link identifiers. Select Tasks and Notes too if you want live links on the destination Mac.

## Read projects outside Daymark

With Tasks and Projects enabled, open **Project folder → Export…**. This export creates plain Markdown files. To import a workspace into Daymark, use **Workspace JSON**.

1. Check the projects to include. **Tasks without a project** creates its own file. Archived and missing projects are excluded, along with their tasks. In a long list, search for part of a name and choose **Select matches** to add those projects.
2. Choose **Include completed work** to add finished tasks and milestones. **Include task notes** adds the text inside each task. Descriptions, open milestones, task titles, checklists, dates, estimates, repeats and tags are included by default.
3. Select **Review files**. Use **Preview** to inspect a file. When Library is on, **Linked notes** offers notes that refer directly to included tasks. Each note starts unchecked. A note marked **Outside selection** also refers to other tasks. Check the full text, tags and source address before including it. Returning to project selection clears the note choices.
4. Click **Choose location…**, select a private destination and click **Save folder**. Open `Index.md` for links into `Projects` and any selected `Notes`. Each export makes a new folder. Later edits in Daymark stay separate.

Decision notes include the topic, revision number, status and any review date. Daymark checks the whole local decision history so an older revision remains marked as replaced even when you leave the newer one out.

The index opens your project files. Task entries link to selected notes, and each note links back to the relevant project files. Other text, including Markdown images and source addresses inside notes, appears as literal text. A prerequisite outside the folder appears without its title. Daymark uses the snapshot taken when you started exporting and caps the combined file size at 64 MiB.

## Review an import

1. Choose **Import…** or **Recover…**, select a file, then choose **Preview**. No records have been added yet.
2. Check the counts. **New** records can be added. **Identical** records are skipped. **Conflicts** keep local records, including a reflection or briefing already saved for the same day, an existing weekly schedule, or a saved view with the same name. On longer lists, choose **Inspect records** to see examples of new tasks and conflicts.
3. Select the types to bring in. Keep related records together where possible. A task imported without its project retains the project ID. Importing the project later reconnects it.
4. If any new open tasks have reminders, choose whether to keep them. When Daymark notifications are enabled, the box starts unchecked. Keeping these reminders can trigger alerts on this Mac. Unchecking the box removes the reminder time from imported open tasks.
5. Choose **Import** to add the selected records. Daymark first saves a complete SQLite backup in the `Backups` folder beside your working database. Choose **Show in Finder** after the import to locate it.

The import runs in one transaction. If the backup or an insert fails, your existing records stay unchanged. If another window or tool changes the workspace after preview, reopen the import to refresh the counts. Repeat imports preserve local edits. Recovery only adds missing records and cannot undo an edit or remove existing records. When you import an older project or recover one from SQLite, Daymark ignores incoming agent run IDs. A link already present on a local project stays intact.

Choose **Verify file…** for a [trial restore](Backups.md#what-verification-covers) in an isolated workspace. Always create SQLite copies with **Save backup…**. Copying an open database in Finder can miss recent changes. Daymark reads a private temporary copy of the selected backup, checks its schema and leaves the selected file untouched.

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

Daymark exports [custom repeats](Recurrence.md) in `repeat_options` as a JSON object. Keep this column with `repeat` and `next_id` to preserve the schedule and the link to its next task.

Keep the UUIDs in `id`, `project_id` and `next_id` when moving Daymark tasks. If another planner uses numeric IDs, rename its ID column to `external_id` to ignore it. Daymark assigns stable IDs based on the mapped fields and occurrence number when `id` is missing. Importing an unchanged list again skips matching rows. Editing a row without an ID can create a new task.

Daymark exports `tags` and `steps` as JSON arrays so punctuation and step IDs survive a round trip. Keep the `daymark_csv` column on exported files. It identifies version 1 and lets Daymark undo its spreadsheet escaping. Daymark quotes every field and prefixes formula-like cells with an apostrophe. Spreadsheet software can change escaping when it saves a file. Review unfamiliar data as plain text and see [OWASP’s guidance on CSV injection](https://owasp.org/www-community/attacks/CSV_Injection).

## Dates and limits

Scheduled days, deadlines and reflection dates stay on the same calendar day across time zones. A scheduled 09:30 stays at 09:30 local time. Creation, completion and focus timestamps are instants. Use whole-second ISO 8601 with a zone, such as `2027-03-12T00:30:00Z`, in `created_at` and `completed_at`.

Workspace JSON uses `format` set to `daymark.workspace` and `version` set to `1`. Files created before `taskViews`, `taskTemplates`, `playbooks`, `workingHours`, `briefings` and `bookmarks` were added still open. Older Daymark builds may ignore these sections. Import files can contain up to 50,000 records and 64 MiB. CSV supports up to 100 columns and 8 MiB per cell. Daymark checks the whole file before preview. Correct any invalid fields or duplicate IDs and try again. For larger workspaces, **Save backup…** still creates a full database copy. The same import limits apply to selective recovery.
