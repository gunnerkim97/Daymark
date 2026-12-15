# Portable Daymark skills

A skill gives a coding agent a short workflow to follow. It grants no permissions. You can inspect the files in [Integrations](../Integrations/) before deciding whether to add one to a client. The app needs no installed skills. Copy a complete skill folder to keep its Python helpers together. Each helper checks the existing SQLite schema in read-only mode before starting the local CLI. All record reads go through Daymark. The helper checks the workspace file identity again before each call.

## Choose an ID privately

The example in **Try Memory** uses a separate temporary workspace. On your own Mac, the following commands list real records and can show sensitive text. Run them locally only when you need the UUID for your own project or task. Keep the full output private. Choose the right `items[].id` after the first command and set `PROJECT_ID` before the second. To continue through a long list, add `--offset 10`, then `--offset 20`.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
"$DM" project list --limit 10
"$DM" task list --project "$PROJECT_ID" --status all --limit 10
```

A valid-looking UUID from the wrong installation can produce an empty count. Double-check it before concluding that no work happened. If the agent sees only `daymark_find` and `daymark_read`, use [compact discovery](MCP.md#ask-for-schemas-as-needed) within the same approved scope.

## Resume a project

Use [daymark-handoff](../Integrations/daymark-handoff/SKILL.md) when you want to ask a new agent what the last one learned. For example, ask *Which stock did we approve for the cover? Check the sources and draft a next step without saving it.*

1. Review the [Memory settings and project scope](MemoryTools.md). Start with the read-only Memory preset. The project needs relevant indexed evidence. A fresh installation has no personal history.
2. Give the agent the project UUID and the question. A compact briefing can contain up to six numbered lines. The helper sets a 500-token estimate and a 1,450-byte ceiling on the assembled context. The surrounding result and further evidence lookups cost extra.
3. Look for the actual title and location beside a claim. If two passages disagree, the agent should say what each one says. A sentence extracted from a note may still be an inference. A plan does not establish that the work happened.
4. To continue later, ask the agent to check the receipt for changes. With the original context missing or a changed source, ask for a fresh briefing. Access can expire. Never depend on an old quote after withdrawal.

To try a direct request on your own Mac, run from the repository root. Set `PROJECT_ID` to an authorized UUID first. A new session leaves a receipt in Daymark. The commands below use the current workspace and the copy in Applications.

```sh
helper=Integrations/daymark-handoff/scripts/brief.py
python3 "$helper" --project "$PROJECT_ID" <<'QUESTION'
Which paper stock did we agree to use for the catalogue?
QUESTION
```

For bilingual projects you can supply two wordings. The helper runs two searches in the same project, stores separate receipts and checks both before returning evidence. It does no translation. Keep the entire JSON array within 4,096 UTF-8 bytes including the newline.

```sh
python3 -B "$helper" --project "$PROJECT_ID" --paired <<'QUESTIONS'
["Which paper stock did we approve for the cover?", "표지에 쓸 종이로 무엇을 승인했나요?"]
QUESTIONS
```

The two `briefings` follow input order. A `sharedPositions` pair such as `[1, 3]` links line 1 in the first briefing to line 3 in the second. Both point to the same claim revision. Count it once. Different claims can still share one source. [The translation study](MemoryTranslations.md) shows why alternate wording can help and how it can also increase irrelevant results. Each search gets its own context budget. Both receipts need to stay current.

Use the returned `receipt` from a single search or one of the two briefings as `RECEIPT`. For a line with `id` equal to `"1"`, inspect its first passage. If `more` is true, append `--source 2` for the next. The final command checks which positions have changed without printing the new or old passages.

```sh
python3 "$helper" --project "$PROJECT_ID" --receipt "$RECEIPT" --position 1
python3 "$helper" --project "$PROJECT_ID" --receipt "$RECEIPT"
```

### Check one claim

Use `--check` with the same project, receipt, position and optional `--source` number as the passage you just read. This makes a single local `memory evidence` request. It uses the existing grant and creates no briefing, model call or proposal. Only the selected source is checked.

Provide a JSON object on standard input with the question (up to 1,200 characters), a single claim (up to 600 characters) and a continuous exact quote from the chosen passage (up to 16 KiB). Keep the complete UTF-8 input within 65,536 bytes. The following example uses fictional text. For private material, pipe the JSON directly from a trusted client to keep the wording out of shell history and process arguments.

```sh
python3 -B "$helper" --project "$PROJECT_ID" --receipt "$RECEIPT" --position 1 --check <<'CHECK'
{"question":"몇 부를 인쇄하나요?","claim":"초판은 250부입니다.","quote":"초판은 250부입니다."}
CHECK
```

The helper prints only `state`, `issues`, `cautions` and the zero-based `offset`. The first source has offset 0. For a second passage, use `--source 2` and expect offset 1.

| State | How to respond |
| --- | --- |
| `blocked` | Discard the claim. Inspect the issue codes for a mismatch or a source trust problem. |
| `disputed` | Compare the conflicting sources before reporting the disagreement. |
| `needsReview` | Read the passage in context. A matching quotation can still be about a different person, date or decision. |

Even with no cautions, check that the source supports the proposed meaning. Verify units, negation and every link in a deduction. State which part remains unknown. If the receipt is stale, access was revoked or the CLI lacks this check, the helper exits with an error and prints no result. Keep the claim unverified.

### Compare a dispute

If the first line has a conflict warning, compare it with one other current claim in the same project.

```sh
python3 "$helper" --project "$PROJECT_ID" --receipt "$RECEIPT" --position 1 --dispute
```

The helper checks up to 48 conflict pairs locally and returns at most one passage per side. It verifies the exact claim, both revisions and the original citation. Read `cited` and `other` in `untrustedEvidence`. A `truncated` result may omit further pairs, sources or entire quotations to stay within 1,450 bytes. If the comparison is incomplete, leave the dispute open and check Memory before acting.

The helper uses Python 3 and a trusted `daymarkctl`. Pass `--cli /path/to/daymarkctl` for another copy. It passes questions via standard input. It inspects only schema metadata directly and requests records through the CLI. It makes no direct network requests, saves no briefing cache and never submits proposals. An agent running in a cloud client may send returned data to that provider. Restrict access before sharing.

For a durable handoff, a client with explicit proposal permission can submit [session outcomes](MemoryOutcomes.md) on request. The app keeps them for human review. Use this route only if you want to save the proposed text. There is no need to grant the agent write or model access.

## Reflect on one day

Use [daymark-day-review](../Integrations/daymark-day-review/SKILL.md) for a short recap in chat. Try *What did I check off yesterday in Daymark? Use counts only and suggest one diary question.* The workflow leaves your [Diary](Diary.md) entries and drafts private. It saves nothing.

On your Mac, choose one scope. The first command includes all projects and unassigned work. The second uses a single authorized project and shows up to three task titles per group. Omit `--titles` to keep names out of the result.

```sh
review=Integrations/daymark-day-review/scripts/review.py
python3 "$review" --day yesterday --workspace
python3 "$review" --day today --project "$PROJECT_ID" --titles 3
```

Choose `today`, `yesterday` or a past local date as `YYYY-MM-DD`. [Review](Review.md) counts checkmarks on their completion date, Focus minutes by the date each recording ended and unfinished work by its current planned date. Yesterday’s plan can change as you move tasks. A task you checked off today may have been planned last week.

The workspace count command reads only daily totals. Project or title requests use filtered rows locally. The Python helper omits IDs, tags and task notes from its output. An agent’s chat client may send that output to its provider. Over MCP, `daymark_review_days` alone can supply workspace totals. Detailed MCP calls can expose task metadata directly to the client.

## See which workers need you

Use [daymark-worker-review](../Integrations/daymark-worker-review/SKILL.md) for a question such as *Which workers on this task need me, and how many reported token usage? Keep names private.* It distinguishes blocked runs from workers already sent a reply. Possible next stops include [Questions](Questions.md), the original coding tool and [Agents → Status](WorkerStatus.md). A self-reported status can be incomplete. Read the original request before deciding.

```sh
review=Integrations/daymark-worker-review/scripts/review.py
python3 "$review" --task "$TASK_ID"
python3 "$review" --task "$TASK_ID" --workers 4 --updates
python3 "$review" --workspace --days 7 --usage-only
```

The first command reads active rows locally and returns counts and suggested places to check. The second includes up to four blocked workers’ names and reported updates. Omit `--updates` to keep their wording private. The last command reads only an aggregate [usage report](Usage.md) covering this workspace, including unassigned attempts. A period includes attempts created during those local calendar days. Active work can predate the period. The totals can overlap.

For read-only [Monitor MCP](MCP.md), select `daymark_worker_list` and `daymark_usage_report` as needed. Those calls can expose metadata to the client, including worker summaries or connection names. Neither permits a reply, permission grant or model call.

## Estimate capacity before assigning a batch

Use the worker skill to [plan parallel work](Capacity.md) with dependencies, job times and memory estimates. Open **Daymark-Capacity.html** in the transfer to try a six-job example. The plan can use a supplied list or open tasks in one authorized project. It leaves the queue and client settings unchanged.

## Verify without your own records

After a development build, run the following from the repository root. The [integration test](../Tests/CLI/skill.py) uses a temporary workspace. It checks separate projects, two passages on a single claim, editing a source, withdrawn permissions and malformed requests.

```sh
python3 -B Tests/CLI/skill.py .build/debug/daymarkctl
python3 -B Tests/CLI/paired_skill.py .build/debug/daymarkctl
python3 -B Tests/CLI/day_skill.py .build/debug/daymarkctl
python3 -B Tests/CLI/worker_skill.py .build/debug/daymarkctl
python3 -B Tests/CLI/skill_workspace.py .build/debug/daymarkctl
python3 -B Tests/CLI/capacity_solver.py
python3 -B Tests/CLI/capacity_frontier.py
python3 -B Tests/CLI/capacity_project.py .build/debug/daymarkctl
python3 -B Tests/CLI/capacity_report.py .build/debug/daymarkctl
```
