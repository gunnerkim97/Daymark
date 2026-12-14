# Review coding sessions on this Mac

Open **Agents → Usage → Session files** to compare measured tokens from Codex CLI, Claude Code and Gemini CLI. You can use this view without configuring a connection or running a model in Daymark.

1. Choose **Choose files…** and select complete session recordings you trust. Choose **Preview**.
2. Check the additional token count for each tool, the number of new and updated sessions, and any skipped files. Cancel to discard the preview.
3. Choose **Import totals**. Use the tool and date menus to narrow the report. Select a daily total to inspect input, output and model families for that UTC day.

**Files only** means these figures stand alone. The same work can appear in Daymark’s [Activity or Insights](Usage.md), a hook report and an exported session. Imports never add to those figures, targets, CSV exports or `daymarkctl usage report`. Session files cannot identify the account’s billing arrangement, subscription allowance, reset time or actual charges. Check the provider for those details.

## What the numbers mean

- **All dates** covers every imported measurement. The 7-day and 30-day windows include today in UTC and the preceding 6 or 29 UTC days. This stays consistent after traveling. Daymark’s own activity report uses local calendar days.
- **Active days** counts dates with positive measured usage in the selection. A missing date has no measured usage in these files. It can still include work.
- **Model families** shows each group’s share of the selection. **Daily totals** compares measured days against the largest day. Expand a row to see that day’s breakdown.
- **Input** includes cache reads where reported. **Output** includes reported reasoning. Missing measurements, interrupted sessions and differences between tool versions can leave gaps.

## Supported recording formats

Use one complete session per file. Choose JSON Lines (`.jsonl`) or a Gemini CLI conversation (`.json`). A chat copied as prose or the stream printed by a command may lack the fields needed here. These on-disk formats can change between tool versions.

| Source | Accepted records and counting rule |
| --- | --- |
| Codex CLI | A [rollout](https://github.com/openai/codex/blob/main/codex-rs/app-server/tests/common/rollout.rs) with `session_meta.payload.id` and `event_msg` records whose payload type is `token_count`. The [protocol](https://github.com/openai/codex/blob/main/codex-rs/protocol/src/protocol.rs) supplies cumulative `info.total_token_usage` input and output. Each positive increase goes to the event’s UTC day. Repeated counters add nothing. Cache and reasoning subsets are already included. Model attribution stays at tool level. A counter decrease or inherited history marker skips the file. [Some recordings lack token events](https://github.com/openai/codex/issues/9660). |
| Claude Code | The supported subset of [transcript JSONL](https://code.claude.com/docs/en/claude-directory) has assistant rows with a timestamp, `sessionId`, `requestId`, `message.id` and `message.usage`. This is an [observed file shape](https://github.com/eidos-agi/claude-session-commons/blob/master/docs/jsonl-schema.md). Daymark combines the [three input categories](https://platform.claude.com/docs/en/build-with-claude/prompt-caching) and takes output once. [Repeated streaming rows](https://github.com/ccusage/ccusage/issues/888) for a request and message use the largest compatible counts and first measurement day. Recognized families are Opus, Sonnet and Haiku. |
| Gemini CLI | A [conversation record](https://github.com/google-gemini/gemini-cli/blob/main/packages/core/src/services/chatRecordingTypes.ts) with `sessionId`, `projectHash` and `messages`, or the [append-only JSONL recording](https://github.com/google-gemini/gemini-cli/blob/main/packages/core/src/services/chatRecordingService.ts) with metadata, messages and optional `$set` checkpoints. Only measured `gemini` messages with IDs and timestamps count. Tool prompts join input and thoughts join output. The [reported total](https://ai.google.dev/api/generate-content) must match their sum. A repeated message ID counts once. Later conversation edits or rewinds leave measured historical usage intact. Recognized families are Neon, Carbon, Hydrogen and Argon. |

Unrecognized model names appear under **Other** for the corresponding tool. Daymark never stores the original model string. Files with invalid token values or inconsistent required fields can be skipped as a whole. Try a complete, finished recording. A selection accepts up to 50 files and 128 MiB total. Each JSONL file can contain up to 64 MiB with 8 MiB per line. Each JSON conversation can contain up to 16 MiB. The reader allows 100,000 distinct measured messages per file.

## Re-import, remove and recover

Select the same file again after more work. An unchanged recording adds nothing, even after renaming the file. An update must retain previously measured messages and preserve or increase each daily family’s totals. A shorter or conflicting copy is skipped. For Claude Code and Gemini CLI, a different session sharing measured messages with an accepted session is skipped in full to avoid double counting. A branch can therefore contain unique work missing from the report. Rewritten identifiers can defeat duplicate checks.

Use **Undo** immediately after an import or removal. If another operation changed the imported data, Daymark asks you to review it again. The trash button clears all imported usage across every tool and date after confirmation, leaving source files and Daymark runs untouched. Disabling Agents hides the view and preserves the records.

Daymark reads only the files you select. It never searches account directories, follows links from a transcript, calls a model or checks provider balances during import. The workspace stores the tool, a fixed model family, UTC day, input and output totals, and opaque duplicate keys derived from session and message identifiers using truncated SHA-256. No exact timestamps, prompts, responses, commands, raw identifiers or file paths are retained. These keys can link copies of the same activity. Keep workspace backups private.

Full database backups preserve imported data, including duplicate keys. Restore a full backup or select the original recordings again to recover the totals. Portable archives omit imported usage. This import has no CLI or MCP command.
