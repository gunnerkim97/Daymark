# Before I start

Use one reminder across similar tasks. A studio worker who missed the fold on a cover can ask to see “Check the spine on a folded sample” when the next jacket goes to press. The check can appear above the Focus clock or beside a task in an ordinary agent request.

## Try it with two tasks

1. Use **⌘N** to capture `Check the jacket today #print +Gallery`. Add `Review the proof tomorrow #print +Gallery` and a third task tagged `#printer`.
2. Control-click the first task in **Tasks** and choose **Before I start…**. Choose **Opening Focus**, select **Tasks tagged #print in this project**, then enter the check.
3. Choose **Review matches**. Look for the first two tasks. The third has a different tag. A tag in an identically named second project will also stay out. Save the check.
4. Open the second task in **Focus**. Click **Why now?** to see the matching project, exact tag and any source. The timer is still available in one click.
5. To diagnose a missing check, select **Rules**, open this rule and choose **Test a task**. Try the third task. The project passes and the tag fails. A task assigned to a different Gallery fails the project check even if both names match. Select **Change task** to try another. Open a match to see a previous response.
6. Try **Before I start** in the Field Guide to test the two tag spellings without writing anything.

A new check starts with only the selected task. You can also choose every open task in an active project. When choosing a task, search for part of a name or enter a complete tag with its leading `#` and press Return. An unassigned tag applies only to unassigned tasks. The matcher ignores letter case, character width and equivalent Unicode spellings, including decomposed Korean. It treats a leading `#` as a tag marker. It uses saved tags and project IDs, so renaming a project keeps its rules.

## Choose what happens next

| Action | When the check returns |
| --- | --- |
| **Checked** | The task changes, you edit the rule or you select **Show again**. |
| **Skip once** | A new matching Focus session or ordinary agent run starts, the local day changes, or the task changes. |
| **Retire for task** | The check stays dismissed on this task through ordinary edits. Choose **Show again** or edit the rule to bring it back. |
| **Rules → Options → Retire for all tasks** | The rule waits in **Rules** until you restore it. Existing responses remain. Restoring the rule leaves tool access off. |

Each choice applies to its own rule and task. The next occurrence of a repeating task has a new ID. It can match a tag or project immediately. A rule for only one task stays on the original occurrence. Finishing work takes that task out of the list.

Manual logs, breaks, Private drafts, Diary requests, Memory extraction, Ask Memory, comparisons and team batches do not consume a skip.

**Reviewed** shows open tasks where you already made a choice. Open a task and select **Show again** to reverse it. **⌘Z** works during the undo notice if the relevant records are unchanged. A deleted record or changed task can block undo. Editing a rule clears its responses and turns off sharing. **Delete rule** permanently removes the rule and responses while preserving the tasks, selected Memory sources and previous backups.

## Use evidence from Memory

Personal wording works with Memory off. To link a lesson instead, enable [Memory](Memory.md), Tasks as a source, the project when assigned and the original source. Open an eligible **Method** or **Failed attempt** and personally confirm it after checking the evidence. Then choose **Confirmed Memory → Find confirmed sources** in the check editor. Select the exact observation and review the matching tasks.

The editor uses current facts with an explicit human confirmation in the same project. It shows up to the first twelve source records per fact, thirty facts per page. A proposal or possible association alone cannot become a check. Jobs that Memory cannot access stay out of an evidence rule. Creating a check leaves all Memory permissions unchanged.

A linked rule stores identifiers and a revision. It reads the claim and selected quote again under current permissions. A disputed, changed, withdrawn, superseded, rejected, expired or forgotten source suppresses its check. Use **Rules** to review or relink it. A replacement version requires a new selection. Disabling Memory leaves personal checks available.

## Private review before sending

Choose **Preparing a request** when setting up a rule. Attach a matching task in **Agents → New run**. The lock beside it opens the local checks. Reviewing a check adds nothing to the prompt and starts no run. The **Run** and **Review request** buttons behave as usual.

An ordinary task attachment can contain its own text. An independently approved [project briefing](AgentMemory.md) can select a related fact under its own permissions. Inspect that request separately. Checks leave fixed requests from other modules, including Private drafts and Diary, unchanged. No other application is monitored.

## Dashboard and tools

Add **Before I start** for the number of tasks with pending checks today. Choose a task for its exact checks. **Upcoming checks** plots today and the next six days. Click any date, including one at zero. Like Today in Tasks, it counts work planned or due that day. A task with both dates on one day counts once there. A task planned and due on different days can appear twice during the week. The chart uses the current pending list. Glance opens the first nonempty day when available. Both views support [five sizes](WidgetSizes.md).

The dashboard omits check wording and quotes. A private task receives a generic label. This includes tasks tagged `private`, `no-memory` or `비공개`, tasks or projects on the Memory exclusion list and project names, task titles, tags or notes caught by the credential screen. The screen cannot recognize every secret. The full module and Focus are intended for the person using the Mac.

An active personal rule can share **totals** through **Rules → Options → Share counts with tools…**. This also includes future matches. Small totals can reveal activity. The read-only `daymarkctl before status` and `daymark_before_status` return the number of shared rules, distinct open tasks with pending checks, remaining checks and tasks for today. The totals omit private tasks, Memory rules, text, names, IDs, tags and dates. With no shared rules the tool returns an error. Revoking access takes effect on the next call. Other tools retain their own permissions.

Turning off **Before I start** or **Tasks** blocks use of checks. Turning off **Focus**, **Agents** or **Projects** pauses the affected rules. Hiding one widget leaves the module available. Full [workspace backups](Backups.md) include check text, references, responses and count grants. Protect them and review grants after restoration. Portable JSON and CSV exports omit this private configuration.

## Verify with fixtures

The core cases in `BeforeTests.swift` and `BeforeMemoryTests.swift` exercise identity, recurrence, stale edits, consent and source revisions. The six-job case changes the source after the third task. The fourth receives no advice until confirmation and relinking. A later full-width tag matches the new wording. This measures routing only. Run the tests in Seoul and Los Angeles time zones to check both civil dates and daylight saving time. The CLI script exercises both MCP revisions and revocation from a second connection. The benchmark creates a temporary workspace with two identically named projects and one exact match per 40 tasks. It times the selected task, a near miss and all matches using a debug core build. Debug previews use temporary workspaces without sending any model requests.

```sh
make check
scripts/benchmark-before.sh 10000
DAYMARK_RUNS=1 DAYMARK_PAGES=before,beforeWeek,beforeRules,beforeTask,beforeFocus,beforeCards,beforeAgent scripts/preview.sh before 1220 832
DAYMARK_PAGES=beforeTrial,beforeMatch,beforeNear,beforeSameName,beforeShared scripts/preview.sh before-try
DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=before,beforeWeek,beforeFocus,beforeEdit scripts/preview.sh before-dark 610 555
DAYMARK_EMPTY=1 DAYMARK_PAGES=before,beforeCards scripts/preview.sh before-empty 610 555
DAYMARK_BEFORE_CHECKS=1 DAYMARK_EMPTY=1 DAYMARK_PAGES=dashboard scripts/preview.sh before-interactions 1220 1000
```
