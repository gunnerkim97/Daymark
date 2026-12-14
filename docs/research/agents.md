# Agent runs people can understand

Research notes, 14 December 2026. These are design recommendations. The app’s feature list and tests determine which providers and controls ship.

## Make one task the unit of attention

[Orca](https://github.com/stablyai/orca) gives a worker a place to run and a clear path back to its result. Its [usage panel](https://orca.dev/docs/agents/usage-tracking) separates account limits, credit balances and estimated costs. [Herdr](https://github.com/herdrdev/herdr) treats a request for human input as an explicit state. Its [reporting protocol](https://herdr.dev/tui/docs/add-herdr-support/) discards late reports by sequence number and tracks session identity across reconnects.

For a planner, lead with **which task needs me and why**. Put blocked work first. Show a short activity sentence, the agent’s role and the last update time. Select a row to see the source task, full result, metering and next action. A dashboard count should open that same filtered list.

- Give each attempt its own ID, linked task, role, provider, model, timestamps and terminal state. A late stream event must never revive a cancelled attempt. Mark an interrupted process as such on relaunch.
- Derive live status from observable events. Ask for a one-sentence outcome before the detailed answer so the same call supplies a useful summary. Keep private reasoning, raw tool payloads and secrets out of the feed.
- Let users review a proposal before it changes their plan. Show what context will leave the Mac and keep the destination visible. Feed articles and saved notes are reference material, never authorization for a tool call.

## Two ways to connect

**Installed coding tools.** Launch the user’s own executable directly with Foundation Process, an isolated working directory, fixed arguments and a prompt on stdin. Drain both output pipes concurrently. Surface cancellation, timeouts, nonzero exits and structured failures. Give each run an independent session for reliable totals.

- [Codex authentication](https://developers.openai.com/codex/auth) can use a ChatGPT account or API credentials. Let the CLI own sign-in. Check `codex login status` before describing the billing route. [Noninteractive execution](https://developers.openai.com/codex/noninteractive) supports `codex exec --json --ephemeral --sandbox read-only --skip-git-repo-check --ignore-user-config -` in a disposable directory with a compatible version. Consume typed item events for activity and the final answer, then `turn.completed.usage` once per turn. Read-only still allows reads. Restrict tools and context independently.
- [Claude Code](https://code.claude.com/docs/en/headless) can emit JSON or verbose streaming JSON. The [CLI reference](https://code.claude.com/docs/en/cli-reference) documents `--tools ""`, `--strict-mcp-config`, `--disallowedTools "mcp__*"` and `--no-session-persistence` for constrained text runs. Project settings and hooks deserve particular care. Bare mode skips normal Claude account sign-in. Follow [Anthropic’s authentication guidance](https://code.claude.com/docs/en/legal-and-compliance) and leave any subscription login inside the unmodified binary. Use an API key for direct Claude requests.
- Use a separate [MCP stdio server](https://modelcontextprotocol.io/specification/2025-11-25/basic/transports) for clients that need task and memory tools. Send only newline-delimited JSON-RPC on stdout. Keep writes opt-in and diagnostics on stderr.

**HTTP providers.** Offer editable base URLs and exact model IDs. Try model discovery on explicit refresh and allow manual entry. Store credentials in [Keychain](https://developer.apple.com/documentation/security/keychain-services) per provider and origin. Disallow redirects to a different origin, require HTTPS off loopback and avoid sharing a cloud token with a local service.

| Provider | Suggested base URL | Integration notes |
| --- | --- | --- |
| [llama.cpp](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md) | `http://127.0.0.1:8080/v1` | Discover loaded models and aliases with GET /models. |
| [oMLX](https://github.com/jundot/omlx) | `http://127.0.0.1:8000/v1` | Apple Silicon service. Model IDs can include a named profile. |
| [Ollama](https://docs.ollama.com/api/openai-compatibility) | `http://127.0.0.1:11434/v1` | Local service. A cloud model selection can still send data off-device. |
| [LM Studio](https://lmstudio.ai/docs/developer/openai-compat) | `http://127.0.0.1:1234/v1` | User starts its developer server. |
| [OpenAI](https://developers.openai.com/api/reference/resources/chat/subresources/completions/methods/create/) | `https://api.openai.com/v1` | POST /chat/completions is the shared text interface for these compatible servers. |
| [Gemini](https://ai.google.dev/gemini-api/docs/openai) | `https://generativelanguage.googleapis.com/v1beta/openai` | Retain the entire base path when adding /chat/completions. |
| [Anthropic](https://platform.claude.com/docs/en/api/messages/create) | `https://api.anthropic.com/v1` | Separate Messages adapter with version header, API key, output limit and typed content blocks. |

## Three different measures

1. **Work done here.** Count runs, failures, elapsed time and reported tokens by day, task, provider and model. Show metering coverage when a server omits usage. OpenAI includes cache hits within prompt tokens. [Anthropic](https://platform.claude.com/docs/en/build-with-claude/prompt-caching) splits input into uncached, cache reads and cache writes. Sum those three once.
2. **Estimated API cost.** Record an observed estimate or a dated price table alongside its source. [Claude’s result total](https://code.claude.com/docs/en/agent-sdk/cost-tracking) can include earlier turns on resume. Avoid summing multiple cumulative snapshots. Estimates do not establish what a subscription customer paid.
3. **Account capacity.** [Codex app-server](https://developers.openai.com/codex/app-server) exposes `account/rateLimits/read` with percentages and reset times. [Claude’s status line](https://code.claude.com/docs/en/statusline) can receive quota windows when supported. Use opt-in reporting, preserve existing configuration and label stale or absent data. A session token count alone cannot predict the next reset.

## Google’s two command-line clients

[Google’s consumer migration notice](https://developers.google.com/gemini-code-assist/docs/deprecations/code-assist-individuals) places personal plan access in Antigravity after 18 June 2026. Keep [Gemini CLI](https://geminicli.com/docs/cli/headless/) available for compatible setups. Its [event definitions](https://github.com/google-gemini/gemini-cli/blob/main/packages/core/src/output/types.ts) distinguish user and assistant content. Read aggregate counts from the final stats. The [policy engine](https://geminicli.com/docs/reference/policy-engine/) permits a per-run deny rule. Escape file-reference markers before writing the prompt to stdin.

[Antigravity CLI](https://antigravity.google/docs/cli/headless/) accepts one JSON user event via stdin with both stream formats enabled. Its [session settings](https://antigravity.google/docs/cli/reference/) allow strict tool permissions. Only use final result usage for accounting. Step totals would double count. Check [plan availability](https://antigravity.google/docs/models/) separately from the [Gemini API model list](https://ai.google.dev/gemini-api/docs/models). Google announced that the Gemini API would route Argon to Carbon at Carbon rates from 15 December 2026.
