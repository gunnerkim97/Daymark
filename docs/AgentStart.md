# Resume Daymark with a new coding account

## Pick up the code first

[Restore the checkout and ideas queue](AccountHandoff.md#continue-development). Your [development log](Development.md) and Git history travel with the code. They work even when Daymark has no personal records. After reviewing which files a new coding session may read, try this request.

> Read AGENTS.md and the latest entry in docs/Development.md. Check git status -sb and the last five commits. Identify the last verified change, the first unfinished check and where the evidence lives. Consult .audit/Ideas.md if present. Keep work local and use disposable test data.

## Check Daymark without signing in

Install the trusted app in Applications. In Terminal, run this from the checkout root with Python 3.9 or later.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
python3 -B scripts/first-project.py --cli "$DM"
```

The [rehearsal](FirstProject.md#command-line-rehearsal) prints **1 of 2 complete**, tomorrow’s **10:00–10:30** booking and a Korean order for 25,000 copies. It removes the temporary workspace. No model runs.

## Connect only what you need

Codex CLI, Claude Code and Gemini CLI use their own [authenticated connections](Agents.md#connect-a-model) for model requests. Install and sign in to your chosen tool with the intended account. Keep old credentials and tokens out of the project. These previews work without any client installed. They leave your workspace and client settings untouched.

```sh
"$DM" mcp --preset memory --tools daymark_memory_session_start,daymark_memory_evidence --list-tools
"$DM" mcp --preset memory --compact --list-tools
"$DM" agent hook --provider codex --template
```

- **Give a client a briefing.** The first preview lists just two read operations for a fresh briefing and its evidence. The second advertises `daymark_find` and `daymark_read` with access to all 16 read operations in the [Memory preset](MCP.md#ask-for-schemas-as-needed). Choose one.
- **Limit the project.** The checkout does not populate Memory. When you have a Daymark project, enable **Projects** and the intended sources in [Memory](Memory.md#choose-what-is-visible). Open **Memory settings → Agents & tools**, enable **Allow clients to read memory tools**, select the project and save. Review the [client configuration](MemoryTools.md#connect-a-read-only-client). For a trusted stdio client, use the chosen command without `--list-tools`. Remove any broader Daymark entry. A briefing leaves a receipt. The client may send quotes to its model.
- **Follow terminal work.** The last command prints hook JSON. Substitute `claude` or `gemini-cli` as needed. Check **Agents → Connections → Set up hooks…** for the destination file. Merge only [Daymark’s handlers](AgentHooks.md#set-up-one-project). After restarting the client, check **Agents → Runs** on its next request.
- **Reuse instructions.** Open [Integrations](../Integrations/) and review the [local skills](AgentSkills.md) for handoffs, day reviews and worker status. Each includes a Python helper. Skills grant no access.
