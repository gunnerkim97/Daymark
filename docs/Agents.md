# Agents

Open **Agents → Connections** to connect a server or installed coding tool. There is no default provider. Give connections distinct names such as “Studio Mac” and “Gemini work account” so the destination is clear before each run.

Use [Teams](Teams.md) to assign roles and compare answers. Open a run to review its recent activity. Daymark keeps up to 32 user-visible progress summaries per run. The history shows reported work and status changes.

Use [Status](WorkerStatus.md) to compare individual workers on the same task. You can request a separately metered summary from a connection you choose. [Conversations](Threads.md) keep follow-ups on the intended branch.

For a rewrite with sensitive details, try [Private drafts](PrivateDrafts.md). Only a reviewed masked message enters the request. The original and restoration key stay in the open window. A masked run is still visible to tools and full backups.

## Start with a task

1. Open **Agents → New run**. Choose a connection and a role. Planner proposes steps, Researcher compares supplied sources, Reviewer identifies risks, Writer drafts copy and Assistant handles general questions.
2. Write a request. For example, “Break the exhibition opening into six steps in dependency order.”
3. Select **Add task** and optionally **Add notes**. Use **Preview request** to inspect the text Daymark supplies. A request may contain 16,000 characters, one task and six notes. Each attached item is excerpted at 6,000 characters. A selected note includes its title, body and source URL. Check URLs for private parameters before sharing.
4. Select **Run** or press ⌘Return. You can leave the page while it runs. The dashboard prioritizes agents that need attention. Select a row to open its result.
5. Use **Save as** on a completed run to create a note, draft a new task or review checklist steps for the linked task. Steps require a bulleted or numbered answer. Clear any unwanted items before adding the rest.

The app sends only the selected material alongside the request and role instructions. It does not follow backlinks or attach the entire project. A CLI may also supply its own system instructions, configuration or account context. The Researcher role compares supplied sources. Bring material into the Library first, for example with an RSS routine, when current information matters.

A task can have private [checks before sending](Before.md#private-review-before-sending). Select the lock next to the attached task to review them. They leave the request unchanged. An independently approved project briefing can include its own evidence.

## Connect a model

| Connection | What to configure |
| --- | --- |
| llama.cpp, oMLX, Ollama, LM Studio | Start the local server, check its loopback URL, then select **Find models** or enter the exact model ID. The server controls model loading and any upstream routing. |
| OpenAI, Anthropic, Gemini API | Add your own provider key and a chat-capable text model. Discovery lists IDs from the provider, which can include unsupported modalities. |
| OpenAI-compatible | Enter the full API base URL, including the version prefix. Daymark appends `/models` for discovery and `/chat/completions` for requests. Use HTTPS off loopback. |
| [Codex CLI](https://developers.openai.com/codex/auth) | Install Codex. Sign in with `codex login` and confirm the intended account using `codex login status`. |
| [Claude Code](https://code.claude.com/docs/en/cli-reference) | Install the unmodified CLI. Run `claude auth login` and check `claude auth status` in Terminal. Use a version that supports restricted mode. |
| [Antigravity CLI](https://antigravity.google/docs/cli/headless/) | Run `agy login`, then `agy models`. This is the Google CLI route for [personal Google AI plans](https://developers.google.com/gemini-code-assist/docs/deprecations/code-assist-individuals). |
| [Gemini CLI](https://geminicli.com/docs/cli/headless/) | Configure a supported `gemini` installation in Terminal. Use a version that supports stream JSON and the policy flag. A shell-only API key is not forwarded. For key-based access use Gemini API directly. |

Google connections offer editable **Neon**, **Carbon**, **Hydrogen** and **Argon** presets. Each selects its full model ID, such as `gemini-4-neon`. You can enter another ID or leave the CLI field blank for the tool’s default. [Model access](https://antigravity.google/docs/models/) varies by product, plan and client version. [Google’s API catalog](https://ai.google.dev/gemini-api/docs/models) says that from 15 December 2026 API requests for Argon route to Carbon at Carbon rates. Choose an available model explicitly.

Coding tools run under the current macOS user with their own login. The app searches standard Homebrew locations, `~/.local/bin`, `~/.npm-global/bin`, `~/.antigravity/bin`, the bundled Codex CLI in Applications and system paths. It does not run login shell scripts. To make a custom installation visible, place a link to the trusted executable in one of those locations. Daymark never imports an OAuth token or treats the CLI as a generic HTTP endpoint.

## Reading activity and usage

- **Runs** groups activity under its source task. Turn grouping off to see individual attempts. Search for a task, connection, model or activity summary, or use the status menu. A retry opens the original request for review and records a new attempt.
- **Usage** includes runs recorded here. Open [Insights](Usage.md) to compare periods, inspect measurement coverage and export measurements. Select a day in the activity chart or change the period. Group by provider, connection and model, or task. Expand a row to open individual results. A dash means no measurement was available.
- Input counts include reported cache hits. The Anthropic adapter adds separate cache reads and writes to ordinary input. Claude Code may report an estimated API equivalent. Other providers use optional connection prices in USD per million tokens. Cached reads use the input price unless a cached price is set. Cache writes use the ordinary input price.
- Only runs with both input and output counts contribute to token totals. Cancelled or failed runs can incur charges without returning usage. Check the provider for account-wide quotas, resets and billing.

## External reporting

Use [Questions](Questions.md) with cooperating local workers. Each can submit a direct question or refer to one exact shared decision. Choose the recipients and track delivery separately from progress.

A separate worker can report progress without screen automation. Use the bundled CLI to begin a run, copy the returned ID and send updates.

```sh
daymarkctl agent begin --agent "Research desk" --title "Review references"
daymarkctl agent report --id "$RUN_ID" --sequence 1 --status running --summary "Comparing two sources"
daymarkctl agent report --id "$RUN_ID" --sequence 2 --status blocked --summary "Choose the publication date"
daymarkctl agent report --id "$RUN_ID" --sequence 3 --status completed --summary "References reviewed" --inputTokens 600 --outputTokens 125
```

The sequence starts at one and must increase. Report cumulative usage for the attempt. Out-of-order reports and late updates after a terminal state are ignored. **Stop tracking** closes an external record only. Use the worker’s own controls to stop its process.

## Data and recovery

Prompts, outputs, task and note references, connection metadata and available usage remain in the local workspace database. Backups include those records. API keys stay in macOS Keychain, scoped to the connection and endpoint. Deleting a connection removes its saved key and preserves run history. Delete an individual run to remove its result and usage from Daymark. This does not delete saved notes, independent CLI records or provider-side logs.

Each CLI process starts in a temporary directory with the prompt on standard input. Daymark requests restrictive tool settings and omits shell credentials. Only use trusted installations and configurations. Provider and administrator settings may also apply. Daymark rejects HTTP redirects. A timeout or app restart can interrupt a run. Review the result and provider history before retrying a potentially billable request.

See the [integration research](research/agents.md) for protocol details and source links.

[Diary](Diary.md) keeps only a generic run, its status, connection and usage in Agents. The request, excerpts and generated text stay outside this history. The selected provider or signed-in client can maintain independent logs.

## Follow-up conversations

Open a completed answer and choose **Follow up**. You can change the role or connection. The context area identifies the number of earlier exchanges. Remove that row to start independently. **Preview request** shows the exact text before sending.

An explicit follow-up carries up to four earlier prompt and answer pairs in chronological order. Each prompt is capped at 1,500 characters and each answer at 4,500. The service follows one branch, so a parallel run on the same task stays separate. Deleting an ancestor shortens the available history. The original attached task and notes are independent controls. To find connected evidence, use **Related** and select each additional note. Daymark sends no unselected neighbor automatically.

Each reply gets a new run ID, live state, model and usage record. You can compare two answers by starting another follow-up from their shared parent.

## Compare the results

[Compare two to four replies](Comparison.md) for the same task or team assignment. Select exact passages, highlight a phrase locally and optionally review a synthesis request. Each original run keeps its own history and usage.
