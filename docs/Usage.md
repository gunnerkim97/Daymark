# Understand agent usage

Open **Agents → Usage**. **Activity** shows days, models and individual attempts. Choose **Insights** to compare two periods, see which measurements are missing and set a personal target for a connection.

[Session files](UsageImport.md) lets you import measured totals from selected Codex CLI, Claude Code and Gemini CLI recordings. This report stays separate so a run recorded in both places cannot inflate Activity or Insights.

## Compare routes

Choose **Last 7 days** or **Last 30 days**. The current period includes today so far. The previous period covers the same number of full calendar days immediately before it. Both use the run’s creation time in your current time zone. A run belongs to one day even if it finishes on another. Retries and follow-ups count separately.

Choose **Runs**, **Tokens** or **Est. USD**. Each row shows the current value above the previous value in the bars, with both numbers in the date columns. The longest bar represents the largest reported value across both periods. Select a row to filter the details and CSV. Select it again or choose **Clear filter** to see all routes.

| Route | What Daymark counts |
| --- | --- |
| Coding CLIs | Runs through Codex CLI, Claude Code, Gemini CLI or Antigravity CLI. A coding tool may use a plan or API billing depending on its own configuration. |
| APIs | OpenAI, Anthropic, Gemini API and OpenAI-compatible connections. A compatible endpoint can be local or remote. |
| Local servers | The loopback connectors for llama.cpp, oMLX, LM Studio and Ollama. Server-side forwarding is outside Daymark’s view. |
| External workers | Attempts started and updated by another worker through the CLI or MCP. Usage comes from that worker’s cumulative reports. |

**Runs** counts attempts recorded in this workspace, including queued, failed and cancelled attempts. One attempt can make several provider requests. Daymark does not scan other tools’ histories, contact providers to check balances or infer a subscription type. For plan limits, reset times and actual charges, check the account used by the tool.

## Trace a number to a run

Under **Run details**, group the current selection by agent, task, provider or connection. Expand a row to inspect the individual attempts. Select an attempt to open its exact run, including its [activity and result](Agents.md). For example, select **Coding CLIs**, choose **Task**, then expand the task to see which model each teammate used.

**Agent** groups team runs by the [member](Teams.md) who handled them. Direct runs use their connection. **Connection** combines team and direct runs that use the same saved connection. Profiles, members and tasks keep their identities after renaming. Workers without a profile use their reported name and provider. Matching display names may have a short ID beside them.

| Measurement | How to read it |
| --- | --- |
| Total tokens | Input plus output from attempts reporting both. Partial counts remain visible on individual attempts. |
| Cached tokens | Cache reads already included in input. The percentage uses only input from fully metered attempts with an explicit read count, including a reported zero. |
| Cache writes | Tokens written to the cache, also included in input. Expand **Measurement coverage** to inspect them. |
| Est. USD | Sum of available estimates. The priced count says how many attempts contributed. An estimate may use saved rates, a CLI’s API-equivalent value or an external worker’s report. |

A dash means the measurement is missing. A reported zero stays zero. **Measurement coverage** also shows how many runs lack estimates. Missing values can occur on any route, including active or interrupted attempts. A partial estimate cannot predict a bill.

To inspect the same recorded usage from the [CLI](CLI.md), run `daymarkctl usage report --days 7 --provider gemini-cli` for Gemini CLI or `daymarkctl usage report --days 7 --provider gemini` for Gemini API. The CLI’s connection breakdown uses recorded names. Insights follows connection IDs, so it can combine a renamed connection’s history and keep identically named profiles separate.

## Set a personal target

Choose **Set target**, pick a saved connection and set a 7-day or 30-day target for runs, tokens or estimated USD. Enter a positive whole number for counts. Dollar targets accept up to four decimal places. Press Return to save.

Each connection has one optional target. It always uses its own rolling period across all filters. Missing usage leaves a coverage warning. **Over target** means the measured amount alone exceeds the target. Targets never block runs, change billing or claim to represent a provider’s quota. The pencil edits the target. The trash button removes only the target after confirmation.

## Export and recovery

**Export CSV** opens a save dialog describing the current period, route and number of attempts. The file includes every matching current-period run, even in collapsed groups. It excludes the previous period and personal targets. Each row contains a UTC creation time, route, provider, status, input, output, cache reads, cache writes and estimated USD. Missing values leave blank cells. The file omits prompts, answers, titles, account and connection names, model names, identifiers, credentials and endpoints. Times and provider names can still reveal activity, so choose a private location.

Runs and targets live in the local SQLite workspace. A full database backup preserves both. Restore the backup to recover the saved targets and history. Portable workspace archives omit them, and the measurement CSV cannot restore them. Removing a connection preserves prior runs and leaves its target available for removal. A new connection with the same name starts separately. Deleting a run removes its contribution from comparisons and targets. Disabling Agents hides the views and preserves the records.
