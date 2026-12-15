# Resume Daymark with a new coding account

**Start with the checkout.** Daymark opens without a work login. Changing your coding account leaves the local workspace in place. If you have never entered anything, skip personal data migration. The code, development history and ideas queue are enough to continue.

## Restore the project

1. Keep a private copy of the entire transfer. If you have `Daymark-Transfer.zip`, expand it into a fresh directory and run `shasum -a 256 -c SHA256SUMS` from the unpacked folder. Use files from a source you trust.
2. [Restore the Git bundle and ideas queue](AccountHandoff.md#continue-development). A clone from the bundle has a local file as its origin. Check `git status -sb` and `git log --oneline -5` before changing anything. An existing checkout can contain newer uncommitted work.
3. Read [DAYMARK.md](../DAYMARK.md) for requirements and [the development log](Development.md) for the latest checks. A disk image, a source ZIP and a working checkout may cover different revisions. Check the build notes before relying on a feature in an older installer.

After deciding which files the new coding client may read, try this first request.

> Read AGENTS.md and the newest entries in docs/Development.md. Check the current diff and recent commits. Identify the last verified change on Mac and mobile, the first unfinished check and the evidence for each. Consult .audit/Ideas.md if present. Keep the work local, use disposable test data and leave my accounts, private workspace and paired devices alone.

## Try Daymark without an account

**Mac.** On macOS 14 or later, drag the trusted app from the disk image into Applications, or [build the reviewed source](../DAYMARK.md#build-from-source). The local image uses an ad hoc signature and lacks Apple notarization. From the checkout root, with Python 3.9 or later, run the [first-project rehearsal](FirstProject.md#command-line-rehearsal).

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
python3 -B scripts/first-project.py --cli "$DM"
```

For a local debug build, set `DM="$PWD/.build/debug/daymarkctl"` instead. Expect **1 of 2 complete**, tomorrow’s **10:00–10:30** booking and a link to the Korean order for **25,000 copies**. The script removes its temporary workspace. To explore the interface without adding records, open **Help → Daymark Guide** or **Memory → Try Memory**.

**iPhone and iPad.** Open [Mobile/Daymark.xcodeproj](../Mobile/Daymark.xcodeproj) from the complete checkout in full Xcode with the iOS SDK. The project shares Swift files with the Mac app. Choose an iOS 17+ or iPadOS 17+ simulator. Installation on a physical device requires your own signing team and an available bundle identifier.

For a disposable example, add `DAYMARK_MOBILE_PREVIEW=1` to the Debug scheme’s Run environment and launch. Open **Today**, search for `lens`, then follow the linked task **Walk the north bank**. Remove the environment variable before opening the regular workspace. See [mobile verification](../Mobile/Tests.md) for simulator checks and the three-device trial.

## Know which search you are testing

| Where | Try this | What supplies the result |
| --- | --- | --- |
| Mac | Press **⌘K**, type a title or `#tag`, then **Return**. **⌘J** opens actions. | [Text search](SearchPerformance.md) works with Memory off. Choose a [global shortcut](Mac.md#search-from-any-app) under **Settings → This Mac** to search from another app. |
| Mac connections | Press **⌘G** in search. Read the relationship under each result. | A current local Memory index, permitted sources and enabled modules. A stale index can leave only direct matches available. |
| Mac meaning | Press **⌘Y** in search and type a description. Use the type filter to narrow the results. | [On-device embeddings](Mac.md#search-by-meaning) from enabled sources. Partial queries stay on this Mac. |
| iPhone and iPad | Open search from **Today** or the iPad sidebar. Select a connected result or its map button. | Saved tasks, projects, notes and their local links. [Meaning](../Mobile/README.md#search-by-meaning) can compare up to 40 recent excerpts on this device. The Mac’s Rust index and model connections stay on the Mac. |

## Pair only when you want live data

[Device sync](DeviceSync.md) is optional. For a development check, use `scripts/check-device-sync.sh` with full Xcode. It uses temporary databases and loopback connections. Preview workspaces and custom `DAYMARK_DATABASE` paths stay outside saved groups.

For your own devices, open **Settings → This Mac → Sync devices…** on Mac, **More → Sync devices** on iPhone or **Sync devices** in the iPad sidebar. Review **Share both ways** before creating a private group. Tasks and projects start selected. Notes, habits and saved diary entries require separate choices on both sides.

Transfer the invitation privately and join the same group. Compare the eight characters beside each device’s status. Anyone with the invitation can join and change shared records. Keep both apps open on the same local network, with mobile apps in the foreground. Offline edits and deletions catch up on reconnect. Resolve competing edits in **Choose between edits**. [Backups](Backups.md) preserve the current records and omit unresolved alternatives. Copy any alternate text you need before moving devices.

## Check an English or Korean answer

Open the [offline Memory replay](MemoryReplay.md) and compare the two garden-show questions. A note can establish whether the show needs an audience while saying nothing about the host. Check the original passage for the subject, date and specific detail requested in either language.

[Ask Memory](MemoryAnswers.md) runs on Mac. Select one to eight passages, review the exact request and approve the draft once. If claims survive the local quotation and evidence checks, review and separately approve a second request. The reviewer receives all selected passages and the surviving claims. Either call can incur charges. An **Unknown** result can miss a real answer. A failed request gives no evidence about the underlying fact.

The [40-question field trial](audits/answer-field-trial.md) is the newest test. Fully supported answers reached 5/10 in English and 4/10 in Korean. Five answerable cases were withheld. Two had correct drafts. Follow the [evidence audit](audits/evidence-next.md) to address dates, changed plans and conflicting accounts together. A new test set is needed after tuning.

In the earlier [32-question bilingual confirmation](MemoryAnswerEvaluation.md), the first checked run fully supported **8 of 16** answerable questions. It withheld three answerable cases and made unsupported claims on **6 of 12** questions with missing evidence. After fixes, the same cases yielded the following results.

| Retest language | Fully supported | False refusals | Unsupported when evidence was missing |
| --- | ---: | ---: | ---: |
| English | 7/8 | 0/8 | 1/6 |
| Korean | 4/8 | 0/8 | 2/6 |

The retest used known questions and preselected passages. Five answerable cases still lacked a fully supported answer. Two were unsupported and three failed review. When judging a new change, test fresh questions in both languages and count false refusals, unsupported replies and failures separately.

## Connect only what you need

Codex CLI, Claude Code, Gemini CLI and Antigravity CLI use their own [authenticated connections](Agents.md#connect-a-model). Sign in to the intended account only when you want to use it. Keep credentials out of the checkout. These previews leave the workspace and client settings untouched.

```sh
"$DM" mcp --preset memory --tools daymark_memory_session_start,daymark_memory_evidence --list-tools
"$DM" mcp --preset memory --compact --list-tools
"$DM" agent hook --provider codex --template
```

- **Brief a client.** The first preview limits access to two read operations. The second advertises `daymark_find` and `daymark_read` with access to all 16 reads in the [Memory preset](MCP.md#ask-for-schemas-as-needed). For a [local citation check](MemoryCitations.md#check-a-proposed-answer), use the evidence operation with a current receipt and position. CLI and MCP cannot approve either desktop model request.
- **Limit the project.** The checkout does not populate Memory. Enable **Projects** and the intended [sources](Memory.md#choose-what-is-visible). Under **Memory settings → Agents & tools**, enable **Allow clients to read memory tools**, choose the project and save. Review the [client configuration](MemoryTools.md#connect-a-read-only-client). For a trusted stdio client, use the chosen command without `--list-tools` and remove any broader Daymark entry. A briefing leaves a receipt. A client may forward quotes to its own provider.
- **Follow terminal work.** The last command prints hook JSON. Substitute `claude` or `gemini-cli` as needed. In **Agents → Connections → Set up hooks…**, check the destination file. Merge only [Daymark’s handlers](AgentHooks.md#set-up-one-project). After restarting the client, check **Agents → Runs** on its next request.
- **Reuse instructions.** Review [Integrations](../Integrations/) and the [local skills](AgentSkills.md) for handoffs, day reviews and worker status. Each includes a Python helper. Skills grant no access.

For another development session, record the commit, outstanding diff, exact checks and any untested hardware in [Development.md](Development.md). The focused desktop checks are `scripts/check-quick-search.sh` and `scripts/check-memory-answers.sh`. Run them in a logged-in Mac session with disposable fixtures. The answer check uses scripted loopback replies, so it exercises approvals and validation without measuring model quality.
