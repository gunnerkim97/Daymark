# Follow work started in Terminal

Use **Agents → Connections → Set up hooks…** if you already run Gemini CLI, Claude Code or Codex CLI in a terminal. Daymark can follow each request and supported subagent, group their activity under a task and flag permission prompts. You keep working in the coding tool. Daymark starts no model, approves no action and reads no transcript.

## Set up one project

1. Open an installed copy of Daymark from Applications. Select the coding tool in **Set up hooks…**.
2. Optionally choose a task. **Every session using this setup will link new requests to that task.** Leave the field empty to track unassigned work.
3. Review **Project file** and the command path, then choose **Copy JSON**. Daymark leaves your settings unchanged.
4. In a trusted project, merge the Daymark handlers into the matching event arrays in the file below. Keep unrelated settings and handlers. Keep this configuration local. It includes the path to your copy of Daymark and may include a workspace task ID. Avoid duplicate registrations at project and user scope.
5. Restart the coding tool. If prompted, review the exact command before trusting it. On your next request, open **Agents → Runs** and choose the session. Select **Activity** for recent updates. Answer permission prompts in the coding tool itself.

| Tool | Project file | What to expect |
| --- | --- | --- |
| [Gemini CLI](https://geminicli.com/docs/hooks/) | `.gemini/settings.json` | A new request starts at `BeforeAgent`. Model, tool and permission events update the run. `AfterAgent` ends the request. [Event reference](https://geminicli.com/docs/hooks/reference/) |
| [Claude Code](https://code.claude.com/docs/en/hooks) | `.claude/settings.local.json` | Main requests and identified subagents get separate runs. Tool failures, interrupts and failed turns have distinct updates. |
| [Codex CLI](https://developers.openai.com/codex/hooks/) | `.codex/hooks.json` | Review and trust the definition in Codex. Main requests, identified workers and measured model attempts are tracked separately within the project. |

Hook names and fields depend on the installed tool version. Review its configuration errors before continuing if it rejects an event. You can omit unsupported optional events, such as model request hooks. Keep the start and finish events for each type of work you want to follow. After moving Daymark, review and update the command paths.

## Try the command without saving anything

The CLI can print the same configuration. Use `gemini-cli`, `claude` or `codex`. To link a task, add `--task "$TASK_ID"` with the UUID from `task list`. The command takes its task only from this flag. An event cannot select a different task.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
"$DM" agent hook --provider gemini-cli --template
```

Preview one synthetic event. No CLI account, network or workspace write is involved.

```sh
printf '%s\n' '{"session_id":"sample","timestamp":"2026-12-14T12:00:00Z","hook_event_name":"BeforeModel","llm_request":{"model":"gemini-4-neon"}}' \
  | "$DM" agent hook --provider gemini-cli --preview
```

The preview includes the model, provider, status and a short activity label. A normal installed hook omits both flags and replies with an empty JSON object, even on a malformed event or a busy workspace. It never returns a permission decision. The hooks run briefly in order, with a one-second timeout in the generated configuration. If a hook is missing, a later event may arrive without a matching start. Such events are skipped. Events larger than 2 MiB are skipped too. This command is available only in the CLI.

## Read the measurements

Find terminal hooks under **Agents → Usage → Insights → External workers**. Runs started by Daymark through a saved coding tool connection appear under **Coding CLIs**. Use [usage details](Usage.md) to compare what was measured.

- A request records progress until the coding tool ends its response. A completed response does not complete the linked task. One request may involve several model calls.
- Known Gemini model labels include Neon, Carbon, Hydrogen and Argon. If the tool reports different recognized models on the same run, Daymark labels it **Multiple models**. Model availability depends on the CLI and account.
- Codex can provide input, output and cache counts on [model request events](https://developers.openai.com/codex/hooks/#premodelrequest-and-postmodelrequest). Daymark adds only valid measurements with a recognizable [attempt or response identifier](https://github.com/openai/codex/blob/main/codex-rs/hooks/schema/generated/model-request.command.input.schema.json). Replayed attempts count once. Missing hooks or fields can leave usage incomplete. Metering is capped at 4,096 distinct measured attempts per run.
- The selected Gemini and Claude lifecycle events provide no reliable per-request input/output split. Daymark leaves those totals blank. It skips Gemini's per-chunk response hooks. For usage reported by a coding tool you can also [run a request through Daymark](Agents.md) or use [explicit worker reports](CLI.md#agents-and-progress-hooks).
- The observer records no prices, account balances or subscription limits. Check the provider for charges.

## Privacy, recovery and removal

The host may send prompts, paths, results and tool arguments over standard input. Daymark keeps short predefined labels and recognized model names, with available measurements, status, times and the chosen task link. It never opens paths from hook events. There is no model call to summarize this material. Coding tools and other installed hooks have their own data policies.

A small routing record stores opaque IDs to match a session and reject repeats. Gemini events are ordered by their timestamps. Other clients can supply turn or prompt IDs. The observer remembers the current and 128 recent turn IDs per session or worker. Older clients without IDs cannot distinguish a repeated start from a new request after completion. A stopped run stays closed. Missing finish events can leave a run active.

**Stop tracking** closes that run without stopping the coding tool. **Settings → Modules** can pause receipt of updates by disabling Agents. To stop future tracking for a project, remove only the Daymark handlers and restart the tool. Deleting a run removes its activity and usage. Opaque routing data may remain to reject replays. A full SQLite backup includes both. Portable content exports and content imports omit these records.
