# Working with Daymark from an agent

The bundled `daymarkctl` executable uses the same Swift services and local SQLite database as the Mac app. The app can be closed. With the app open, edits appear on its next refresh. The MCP server uses standard input and output and opens no listening socket.

## First read

For an installed app, use the executable in its bundle. From a checkout, run `make build` to include the Rust memory library and replace the first line below with `DM="$(swift build --show-bin-path)/daymarkctl"`.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
"$DM" --help
"$DM" workspace today
"$DM" task list --status open --limit 10
"$DM" graph context --query "studio" --characters 1800
```

The CLI prints one JSON object on success. On failure, it exits nonzero and writes a JSON error to stderr. Help is plain text. Run `"$DM" task add --help` for exact fields and choices. Set `DAYMARK_DATABASE` to an absolute SQLite file path to use a separate workspace. The parent directory and file are created if needed.

### Use a scratch workspace

For a guided run, try the [exhibition rehearsal](FirstProject.md#command-line-rehearsal). It checks a schedule, a completed task and a Korean source link in a temporary project.

The following example exercises the capture and scheduling workflow in a temporary database. The environment override lasts for the subshell.

```sh
(
  folder="$(mktemp -d)" || exit 1
  export DAYMARK_DATABASE="$folder/demo.sqlite"
  "$DM" task add --title "Proof the catalogue" --day tomorrow --duration 45 --priority 2
  "$DM" task add --title "Meet the printer" --day tomorrow --time 10:00 --duration 30
  "$DM" plan preview --day tomorrow --start 09:00 --end 12:00 --gap 10
  # To test an approval, review the preview and its digest before proceeding.
  printf 'Paste the approved digest or press Return to skip saving. '
  IFS= read -r digest
  if [ -n "$digest" ]; then
    "$DM" plan apply --day tomorrow --start 09:00 --end 12:00 --gap 10 --digest "$digest"
  fi
  "$DM" plan day --day tomorrow
)
```

A preview leaves the records untouched. The optional approval happens inside the same temporary workspace. Once the closing parenthesis runs, the shell returns to its ordinary workspace. A changed proposal needs a fresh preview and review. Both tools use local task records. Calendar availability obtained by the desktop app remains private to that app.

## MCP configuration

Open **Settings → Data & tools → Agent access → Choose MCP tools**. Choose a [focused preset or individual tool names](MCP.md), inspect the access level and copy the JSON. **All tools** with read-only access and every tool selected reproduces the original configuration shown below.

```json
{
  "mcpServers": {
    "daymark": {
      "command": "/Applications/Daymark.app/Contents/MacOS/daymarkctl",
      "args": ["mcp"]
    }
  }
}
```

Use `daymarkctl mcp --preset planner --list-tools` to inspect a preset without opening your database. Choose the narrowest access that covers the client’s job. Restart the server after changing the arguments.

| Server arguments | Access |
| --- | --- |
| `mcp` | Read task and project data, notes, graph context, schedules, agent history, usage, routine outcomes and focus records. Can preview plans and prompts. |
| `mcp --propose` | Also submit [Proposals](Proposals.md) for desktop review. This option excludes `--write` and `--allow-models`. |
| `mcp --write` | Also submit proposals, create and edit tasks, projects and notes, apply reviewed schedules, control focus, report external agent activity and cancel runs. |
| `mcp --write --allow-models` | Also launch a saved model connection. Prompts and selected context can go to a remote provider and incur costs. |

Only connect clients you trust. Even read access can expose private notes, task details and stored agent answers to the client or its model. Hiding a module changes what the app shows. It does not revoke access to records. Keys stay in Keychain. Configuring a provider and creating, enabling or running routines are CLI or app actions. The MCP catalog excludes them in every access mode.

The CLI is a direct local interface. It accepts explicit edit commands without the MCP server’s `--write` option. Model execution and the creation, resumption or manual execution of a model routine still require `--allow-models`.

[Private drafts](PrivateDrafts.md) keeps original text and restoration values out of the command interface. Masked runs appear in `agent list` with `maskedDraft: true`. Authorized callers of `agent show` can read their masked request, reply and usage.

## Command reference

Every MCP tool is named after a CLI command. For example, `task list` becomes `daymark_task_list`. MCP arguments use the CLI field names without leading dashes and with native JSON types. List commands accept `limit` and `offset` when shown in help. A paginated response includes `items`, `total` and an optional `nextOffset`. Page sizes default to 50 and reach 200.

| Commands | Common use |
| --- | --- |
| `workspace backup` | Compare seven workspace categories with the [last verified backup](Backups.md). Private categories and overall recovery counts stay in the app. Read-only. No file access to the saved backup. |
| `workspace today`, `review days` | Check today’s load and active agents, or summarize a period ending on `--day` with `--days`. |
| `returns status` | Count explicitly shared [Return windows](ReturnWindows.md), readiness marks and overnight pairs. Read-only. Ordinary task access applies separately. |
| `replan preview`, `replan apply` | [Move missed or overlapping work](Reschedule.md) across one, three or seven days. Use the app to include Apple Calendar. |
| `decision list`, `decision show` | [Decision log](Decisions.md) with due dates, revision history and checks on cited notes. |
| `decision preview`, `decision record` | Review a choice or revision. Repeat the inputs with the returned ID and digest to save it. |
| Task stage and filter | Use [progress](TaskBoard.md) values todo, doing and hold with task add or update (stage), task list (status) and view preview (state). |
| Compare worker answers | [Inspect and compare passages](Comparison.md) from completed runs. Review each request before authorizing a model synthesis. |
| `meeting prepare` | Preview a [question-led agenda](MeetingPrep.md) with task and note references. Read-only. |
| `review estimates`, `focus log`, `focus correct` | [Compare estimates to finished work](TimeEstimates.md) and manage manual time entries. |
| Agent playbooks | Use [list, show, add, update and preview](Playbooks.md) to prepare a reusable prompt. With a profile, both playbook and agent previews return a digest you can supply to `agent run` to reject changed messages or connections. |
| Reading list | Use reading list, show, preview, save, mark, review and apply to work with [collected articles and GitHub stars](ReadingQueue.md). |
| `map find`, `map around`, `map route` | Trace saved connections and shortest paths across six kinds of records in the [workspace map](WorkspaceMap.md). |
| `path show` | Open [dependency stages or the longest unfinished chain](Dependencies.md). Filter with `--view stages`, `chain` or `ready`. |
| `task occurrences`, `task advance` | Preview upcoming [repeats](Recurrence.md) or review and apply a skip without marking missed dates complete. |
| `task list`, `task show` | Filter by assigned day, status, project, tag or text. Use `--status ready` or `--status waiting` for [linked tasks](Dependencies.md). Use `--id` for notes, steps and warnings. |
| `requirements status` | Read three counts for [one explicitly shared brief](BriefReview.md#dashboard-and-tools) for up to 30 minutes. No parameters, identifiers or text. |
| `paper status` | After [sharing in Paper return](PaperReturn.md#optional-totals-for-tools), read only waiting page and confirmed task counts. No file argument. |
| `task add`, `task update`, `task step` | Set a literal title, notes, project, checklist, tags, priority, duration, repeat rule, day, start, deadline or reminder. Use `task step --id TASK --title TEXT` to append or include `--step STEP --done true` to check one step. |
| `task complete`, `task reopen` | Advance recurring tasks through the same service as the app. |
| `workspace search` | Search visible text from multiple record types. Use `--query`, optionally `--kind` and `--limit`. Prefix a tag with #. |
| `view list`, `view tasks`, `view preview`, `view add`, `view update` | Inspect, preview and save [live task views](TaskViews.md). Apply the ID of a view to `view tasks --id UUID`. |
| `brief show`, `brief set` | Inspect daily [briefings](Briefing.md), then use the returned version to set priorities or an intention while keeping the existing schedule. |
| `project list`, `project add`, `project update` | Group tasks, set colors and archive projects. |
| `batch preview`, `batch apply` | Convert [a list of tasks](Batch.md) from plain text or Markdown. Reuse the reviewed digest. |
| `split preview`, `split apply` | [Divide one task](TaskDivision.md) into sessions, optionally placing each one into a free time slot. |
| Goals | [Outcomes and check-ins](Goals.md) with goal list, show, add, measure, checkin and update. |
| Run of show | [Running orders and timing](RunOfShow.md#cli-and-mcp). Read the live clock or rehearsal history and propose a draft. The operator controls every live transition. |
| People | [Check-ins and commitments](People.md). Use `people list` for names, dates and counts. Use `people show` to read one profile or `people actions` to review a linked meeting. |
| File claims | [Coordinate overlapping edits](FileClaims.md). Only `claim counts` reaches MCP. The remaining `claim` commands require a desktop-issued pass for one run and repository. |
| Agent proposals | [Proposals](Proposals.md) with `proposal list`, `proposal show`, `proposal preview` and `proposal submit`. Only the desktop can approve a group. |
| Daily goals | [Habits](Habits.md) with `habit list` and `habit history`. Use add, log and update to manage daily counts and targets. |
| Task bookmarks | [Pick up work](Handoff.md) with handoff list, show, save and clear. Writes require the reviewed version. |
| `plan options`, `plan place` | [Compare openings for one task](TimeOptions.md) and book a reviewed suggestion by digest. Excludes Apple Calendar. |
| `plan forecast` | [Check open time](Forecast.md) after upcoming deadlines or try a new duration. Read-only. Excludes Apple Calendar. |
| `plan fit`, `plan reserve` | Find an opening and [choose one task](WhatFits.md). Repeat the options, task ID and reviewed digest to reserve it. |
| `plan capacity` | Return free intervals, protected breaks and remaining minutes by date. |
| `outline preview`, `outline apply` | Review a [project outline](ProjectPlans.md) from text or a completed agent run. Apply the same inputs with the preview digest to create the project and linked tasks together. |
| `project summary`, `project milestone` | Review open dates, effort and items needing attention. Link a milestone to a task in the same project. |
| `plan day`, `plan preview`, `plan apply` | Read blocks and conflicts, then propose and commit a schedule. See [Planner](Planner.md). |
| `note list`, `note show`, `note add`, `note update`, `note promote` | Search and edit notes or turn one into a task. Use `--task`, `--source` and `--links` to preserve context. |
| `meeting add`, `meeting update`, `meeting action`, `meeting preview`, `meeting apply` | Capture [meeting decisions and follow-ups](Meetings.md). Review matches before creating or attaching any tasks. |
| `research citations`, `research answer` | [Review a draft’s source numbers](Citations.md) or inspect a previous answer. Include the returned draft digest to guard against stale sources when saving. |
| `graph audit`, `graph review`, `graph resolve` | [Review written links](LinkReview.md) and the proposed destinations. Resolving one choice requires a fresh digest and write permission. |
| `connection history`, `connection models`, `connection attempts` | [Compare connections](ConnectionHistory.md) or inspect past attempts by model, task, role and period. Read-only. |
| `graph recall`, `graph passage` | [Search passages and verify citations](Recall.md). Include linked context only when requested. |
| `memory search`, `memory retrieve`, `memory session_start` | Search approved Memory sources, examine individual claims and get a budgeted briefing. See [Memory tools](MemoryTools.md) for the sixteen read operations, two opt-in proposal actions and the optional `reuse` protocol. |
| `memory session_end`, `memory consolidate` | Propose a handoff or a single claim after separate desktop approval. |
| `graph path`, `graph cluster` | Follow [note paths](MemoryPaths.md) and inspect the shared tasks and tags behind optional suggestions. |
| `graph related`, `graph context` | Inspect relationships or retrieve excerpts around a task, note or query. See [Library](Library.md). |
| `focus break`, `focus mark` | Take a break or leave a short note on a work session. A break adds no time to your work history. |
| `focus status`, `focus history`, `focus start`, `focus pause`, `focus resume`, `focus finish` | Manage the [shared focus timer](Focus.md). For example, `focus start --task TASK --minutes 25`. |
| `agent profiles`, `agent preview`, `agent run`, `agent list`, `agent show`, `agent cancel` | Inspect saved destinations, review the exact prompt, invoke a connection and check individual results. |
| `worker list`, `worker preview`, `worker summarize` | [Review one worker’s activity](WorkerStatus.md). Summarization requires a preview digest and model access. |
| `agent thread` | Inspect [conversation branches](Threads.md) and the exchanges available to a follow-up request. |
| `agent team` | Inspect [team roles](Teams.md). Filter `agent list` and `usage report` by `--member` or `--batch`. |
| `agent begin`, `agent report`, `usage report` | Track external workers and aggregate measured usage. |
| `routine list`, `routine history` | Inspect scheduling status and results, including note and run UUIDs. |
| `routine sample` | Try [feed filters](Routines.md) against supplied sample responses offline. |
| CLI only — `routine preview --fetch true` | Request the specified public sources for a one-time preview without saving a routine. |
| CLI only — `agent connect`, `routine add`, `routine run`, `routine enable`, `routine disable` | Configure loopback or coding CLI connections and operate [Routines](Routines.md). Automatic checks require the Mac app to be running. |

Use record UUIDs from responses. For concurrent editing, pass a returned `version` back as `--ifVersion` when updating a supported record. If the edit is rejected, reload and reconcile the change. Dates accept local `YYYY-MM-DD`, `today`, `tomorrow` and `yesterday`. Clock times use `HH:mm`. ISO timestamps in the output use UTC. For tasks, use `localDay`, `localDeadline` and `time` for display. Clear a date, time, project, note source or task link with `none` where offered. Clear list fields with an empty array.

Use comma-separated lists for simple flags. For multiline text, commas inside a field, or private prompts, use `--json -` with a single JSON object on stdin. This keeps content out of shell arguments. Do not put API keys in prompts or arguments. Configure cloud access in **Agents → Connections**.

```sh
printf '%s\n' '{"title":"Proof copy","steps":["Compare paper, ink and trim","Check page count"]}' \
  | "$DM" task add --json -
```

## Review an import or schedule

With `batch preview`, supply `text` and optionally a default `project` and `shortcuts` flag. Results include each source line, recognized metadata, selected state, issue and duplicate status. Review all pages before calling `batch apply` with the same inputs and `digest`. Explicit `lines` are one-based source line numbers as strings. This can intentionally include a duplicate or a checked row as a new open task. Changing the selection requires another preview.

```sh
"$DM" project summary --id "$PROJECT_ID"
"$DM" project milestone --id "$PROJECT_ID" --title "Proof ready" --day tomorrow --task "$TASK_ID"
"$DM" graph path --from "$START_NOTE" --to "$END_NOTE"
"$DM" graph cluster --id "$START_NOTE" --hops 2
"$DM" plan capacity --day tomorrow --days 5 --gap 10
```

Capacity slots use minutes since local midnight and exclude the end time. `540` means 09:00 and `1440` means the following midnight. Daymark tasks, including blocks crossing midnight, and any saved work week affect capacity. Omit explicit start and end times when saved hours are on. Apple Calendar is read by the desktop app alone. Check the desktop proposal when busy time from other calendars matters. Preview and apply recheck availability. If a task, working hours or the current minute changes the proposal, obtain a new preview.

## Agents and progress hooks

[Questions](Questions.md#connect-a-worker) lets cooperating external workers ask for a decision and collect the reviewed answer. The CLI handles exchange and MCP offers counts only.

The CLI-only `agent hook` adapter can report activity in Gemini CLI, Claude Code and Codex CLI. Use [the setup guide](AgentHooks.md) to review each tool’s JSON and what Daymark retains.

For a new worker, call `agent begin` once and use its returned `id` as `RUN_ID`. Set `TASK_ID` to the related task’s UUID. A higher sequence number replaces the current summary. Replays, older sequences and updates after a terminal state are ignored. Report cumulative usage and leave missing measurements unspecified.

```sh
"$DM" agent begin --title "Check print proofs" --agent "Production" --task "$TASK_ID"
"$DM" agent report --id "$RUN_ID" --sequence 1 --status running --summary "Comparing page counts."
"$DM" agent report --id "$RUN_ID" --sequence 2 --status completed --summary "All pages match." \
  --inputTokens 1360 --outputTokens 148 --cachedInputTokens 940
"$DM" agent list --task "$TASK_ID"
"$DM" usage report --task "$TASK_ID" --days 7
```

To call a saved model, choose a profile UUID from `agent profiles`. Preview the prompt and context first. A task contributes its own details. Notes are included only when selected by `--noteIDs`. A follow-up with `--parent` includes excerpts from up to four previous prompts and answers, even if the new connection is different. Review the destination before sending.

```sh
"$DM" agent preview --role reviewer --prompt "What is missing?" --task "$TASK_ID"
"$DM" agent run --allow-models --profile "$PROFILE_ID" --role reviewer \
  --prompt "What is missing?" --task "$TASK_ID"
"$DM" agent preview --parent "$RUN_ID" --prompt "Which change should I make first?"
```

For an already-running local server, `agent connect --provider llama.cpp --model MODEL_ID --endpoint http://127.0.0.1:8080/v1` saves a profile. Substitute the actual model ID and address. For a signed-in coding tool, use a provider such as `codex`, `claude`, `gemini-cli`, `agy`. See [Agents](Agents.md) for provider setup and usage limits.

## Protocol and verification

The server supports newline-delimited JSON-RPC over [MCP stdio](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio) with a 2 MiB incoming frame limit. It implements [modern per-request metadata and discovery](https://modelcontextprotocol.io/specification/2026-07-28/basic/versioning) for 2026-07-28 and the [legacy initialization handshake](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle) for 2025-11-25. Use `tools/list` for the live catalog. Successful calls return both structured JSON and equivalent text. Tool execution errors set `isError`. Send `notifications/cancelled` with the original request ID to cancel a long-running model call.

Run `scripts/check-cli.sh` to build and exercise the executable. Set `DAYMARKCTL` to a packaged executable path to test that exact build. Tests use a temporary database and a local HTTP fixture with no model credentials.

The CLI-only `routine tick` action runs due local plans and network feeds once. It honors the desktop Routines switch and skips agent jobs even with `--allow-models`. A macOS launch agent can call this command with explicit opt-in in Settings. It does not appear in MCP tool lists.

See [Rehearsal](Rehearsal.md#agent-access) to list due cards, check a source or propose a question for desktop approval using a Recall anchor.

## Research questions and citations

Start with a note UUID from `note list` or `note add`. Research works against Library records. It does not fetch a URL or invoke a model. The Research page also supports importing articles, Crossref results and selected PDF pages.

```sh
"$DM" research add --title "Which paper holds detail?" --sources "$NOTE_ID"
"$DM" research show --id "$QUESTION_ID"
"$DM" research attach --id "$QUESTION_ID" --sources "$SECOND_NOTE_ID"
"$DM" research review --id "$QUESTION_ID" --source "$NOTE_ID"
"$DM" research highlight --id "$QUESTION_ID" --source "$NOTE_ID" \
  --quote "a unique passage copied from the note" --comment "Check how this was measured."
"$DM" research answer --id "$QUESTION_ID" --answer "The comparison needs a second sample [1]."
```

Replace the quoted text with a passage that appears exactly once. The answer becomes a new Library note. Each revision links to the previous one and includes the reference list. Read the citation numbers in `research show` before writing. Include `--ifVersion` with the latest question version to reject concurrent changes. The source rows include their own versions. Recheck those after reading the notes if another person or tool may have edited them.

See [Canvas commands](Canvas.md#cli-and-mcp) to read live boards, place cards, draw arrows and save versions.

[Listening commands](Listening.md#cli-and-mcp) list clip times, request caption excerpts and mark intervals on a checked recording version.

[Proofs](Proofs.md#command-line) supports reviewing an issue list and flagging a pixel region on an exact revision.

[Desks](Desks.md#tools-and-storage) exposes names and counts through `desk list` and `desk show` for desks you have chosen to share.

[Transforms](Transforms.md#cli-and-mcp) infers a column rule from a supplied example with `transform infer`. Use `transform list` and `transform preview` to apply saved rules with tool access.

[Table Lab](TableLab.md#share-a-finding) exposes only explicitly shared snapshots through `table list` and `table show`.
