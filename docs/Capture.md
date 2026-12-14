# Quick capture

Press **⌘N** to write one task. Daymark reads English and Korean shortcuts on your Mac. You can mix languages in the same line. Open the question mark beside **New task** for examples in either language. No model or calendar connection is needed.

```text
Review the proof tomorrow at 3pm for 45 minutes due Friday #print
교정본 검토 내일 오후 3시 45m 금요일까지 #인쇄
```

Both lines plan work for tomorrow at 15:00, reserve 45 minutes and set a separate Friday deadline. Check the actual dates in the card. Near the end of the week, Friday might be earlier than tomorrow. Type a specific date or `next Friday` for the following week.

## On an empty Today card

Enter a plain title and press **Return** to add it for today. Choose **Undo** to remove it. If Daymark recognizes shortcuts, the card shows the date, time and other details it can fit. Press **Return** to review the full draft before saving. Choose **Keep as title** to save a phrase such as “Discuss Friday” literally for today.

When a draft starts here, a tag or duration on its own keeps the task on today’s list. An explicit date wins. A deadline without a start date goes to Inbox. Pasting several lines opens list review on Return and preserves checklist indentation.

## New task shortcuts

| Key | Action |
| --- | --- |
| **Return** | Save the task. |
| **⌘Return** | Open Details to adjust the draft before saving. |
| **Esc** | Close the draft. |
| **⌘Z** | Undo the new task in the main Daymark window while the confirmation is visible. |

Choose **Add a list** for [multiple tasks or a checklist](Batch.md). A floating panel is available from the [Mac menu bar](Mac.md). The panel returns you to the app you were using when you save.

## What Daymark reads

Use spaces between shortcuts. A single line can include a planned day, a deadline, a time, an estimate, a repeat rule, a priority, a project and several tags.

| Field | English or numeric | Korean |
| --- | --- | --- |
| Day | `today`, `tomorrow`, `the day after tomorrow`, `in 3 days`, `2027-04-16` | `오늘`, `내일`, `모레`, `3일 후` |
| Weekday | `on Monday`, `this Friday`, `next Tuesday` | `월요일`, `이번 주 금요일`, `다음주 화요일` |
| Start | `09:05`, `3pm`, `at 3:30 pm`, `at noon` | `오전 9시 05분`, `오후 3시`, `오후 3시 반` |
| Estimate | `45m`, `1h30m`, `for 2 hours` | `45분`, `1시간 30분`, `2시간` |
| Deadline | `due Friday`, `by tomorrow`, `due:2027-04-16` | `금요일까지`, `내일 마감`, `마감 2027-04-16` |
| Repeat | `every day`, `every weekday`, `every Monday`, `every month`, `every year` | `매일`, `평일마다`, `매주 월요일`, `매달`, `매년` |
| Project | `+Studio`, `+"Field journal"` | `+촬영`, `+"사진 일기"` |
| Tags | `#draft #print` | `#초안 #인쇄` |
| Priority | `!` low, `!!` medium, `!!!` high | `!` 낮음, `!!` 보통, `!!!` 높음 |

A weekday refers to its next occurrence, including today. **This** and **next** refer to Monday through Sunday of the current and following week. Use `on Monday` within a sentence, or put `Monday` at the end. `Read Friday Night Lights` keeps its full title.

A time without a day uses today. Without AM or PM, times use the 24-hour clock. In `오후 3시 45분`, the minutes belong to the start time, 15:45. For a 45-minute task starting at 15:00, type `오후 3시 45m`. A deadline alone leaves the task in the Inbox. Deadlines use whole days. To include both a start and a deadline, put the time with the planned day first.

A repeat starts today unless you supply a day. A weekday repeat on the weekend starts on the next working weekday. Completing a repeating task creates the next occurrence with unchecked steps and the same number of days between plan and deadline.

A named project takes precedence over the active project. If no active project matches, the single-task preview offers to create one. Undo removes the new project with the task if both are unchanged and unlinked. [List capture](Batch.md) only assigns existing projects.

## Keep the original wording

Choose **Keep original text** to turn off all shortcuts for a draft. Use **Use shortcuts** to restore the preview. Double quotes protect a passage and stay in the title. A backslash before one shortcut protects just that word and drops the backslash.

```text
Read "Tomorrow at 9" \#literal #reading
```

This stores `Read "Tomorrow at 9" #literal` with one tag, `reading`. A line made entirely of shortcuts stays a literal title. Conflicting dates, repeated estimates or ambiguous project names need a correction or a decision to keep the original text. A skipped local time during a daylight saving change needs a different time.

The [CLI and MCP](CLI.md) use the same parser for `batch preview`, including one-line previews. `task add --title` treats the title literally. Saved shortcuts become ordinary task fields and are included in [workspace backups and task archives](Portability.md).
