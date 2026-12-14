# Keep Daymark when you change accounts

**Keep the whole `Daymark-Transfer.zip` file.** Unpack it into a fresh directory and open **Start Here.md**. From the unpacked directory, `shasum -a 256 -c SHA256SUMS` checks all the included files. The optional [Daymark Delivery](Delivery.md) app can compare the included manifest against the **Delivery** folder before you expand anything inside.

Daymark runs without a work login. Changing a model account under the same macOS user leaves your workspace in place. Before losing access to a Mac or home folder, save these files somewhere private that you control.

| Keep | Purpose |
| --- | --- |
| Latest disk image and matching `.sha256` | Install the app |
| `Daymark.bundle` | Recover the committed project and Git history |
| `Daymark-source.zip` and `Daymark-ideas.zip` | Read source, research and the development queue without Git |
| `Daymark-Tour.html` | [Browse every screen](OfflineGuide.md) in English and Korean |
| `Daymark-Memory-Replay.html` | [Compare recorded search rankings](MemoryReplay.md) for 20 English and Korean examples without running a model |
| `Daymark-Capacity.html` | [Compare worker schedules and finish times](Capacity.md) using six example jobs |
| `Daymark-Changes.zip` | [Compare two exported sets of relationships](Changes.md) without opening Daymark |
| `Daymark-skills.zip` | Review [three optional coding-agent skills](AgentSkills.md) |
| `Daymark-Delivery.zip` and `Daymark manifest.json` | Check the eleven visible files in Delivery |
| Personal backup and Workspace JSON, if you have records | Preserve private work separately |

Check `git status -sb` for edits made after the snapshot. Save those separately.

## Open a clean installation

On macOS 14 or newer, run `shasum -a 256 -c Daymark-*.dmg.sha256` in the folder containing the image and checksum. A match verifies the bytes. Use files from a trusted source.

Open the disk image and drag **Daymark** to **Applications**. The local build has an ad hoc signature and lacks Apple notarization. If macOS blocks it, build from reviewed source. A new macOS user starts with an empty workspace. Try **Help → Daymark Guide** or **Memory → Try Memory**.

The December 15 local image with SHA-256 `75a1fc13ee3a5351b4e72efe662f9389d882ed342bc42ac545020b64708a8cd9` uses the app sources at `dcf338f`. In **Routines → Reading**, click **Mark read** or **Mark unread**. The source checkout includes a subsequent [shortcut fix](Keyboard.md#get-around) in `0675a2b`. A build from that checkout uses ⌥⌘U to toggle read status and ⇧⌘U to browse modules. The app’s CLI, Rust library and model helper have the same source in both revisions.

## Move your work

Skip the transfer for an empty workspace. The default database lives at `~/Library/Application Support/Daymark/Daymark.sqlite`.

1. Finish timers and save drafts. Open **Settings → Data & tools → Backup & transfer → Transfer checklist**. Save a full backup and export Workspace JSON. Choose categories explicitly, including **Diary** if desired. Verify the JSON and keep its checksum.
2. On the new Mac, choose **Verify file → Compare** and check the transferred JSON. Review the import and confirm a project, its tasks and linked notes. [Recovery](Backups.md) adds only [portable categories](Portability.md). Full backups also hold settings, agent history and Memory approvals. Keep these unencrypted files private.
3. Keep original media separately. [Memory](Memory.md#keep-a-copy-or-recover) can rebuild its index from approved sources.

API keys stay in Keychain. Coding tools use their own sign-ins. Pause automated [routines](Routines.md) before switching accounts. Recheck [connections](Agents.md), [hooks](AgentHooks.md), [Memory access](AgentMemory.md) and macOS permissions before resuming. [Model weights](Embeddings.md) are separate downloads.

## Continue development

In the unpacked **Daymark-Transfer** folder, clone into a new folder. The resulting `origin` points to the local bundle.

```sh
git clone --branch main Delivery/Daymark.bundle Daymark
cd Daymark
git fsck --full --no-dangling
unzip -n ../Delivery/Daymark-ideas.zip -d .audit
git status -sb
```

If you kept just the bundle and the ideas archive together, omit the two `Delivery/` prefixes. Open `.audit/Ideas.md` for the development queue. Read the latest [development log](Development.md) and [contributor instructions](../AGENTS.md). Install Swift 6 with the macOS SDK, Rust 1.89 or newer with Cargo, and Python 3.9 or later. The first build needs cached Rust dependencies or network access. Run `make build` and `make check`. In a logged-in Mac session also run `scripts/check-ui.sh`, `scripts/check-changes.sh` and `scripts/check-delivery.sh`. See [packaging](../README.md#build-from-source) for a universal disk image and optional Apple silicon helper.

To resume with a different signed-in coding client, use [Start with the new account](AgentStart.md). It includes a local rehearsal and read-only configuration previews.

## Make another local transfer

Review the committed history, [ideas folder](Development.md) and packaged artifacts before sharing anything. Private data in tracked files or old commits will travel with the bundle. Start with clean `main` and the corresponding local outputs in `dist`. Generate the [offline tour](OfflineGuide.md#regenerate-the-file) and run the steps below. The optional helper needs [verified cached inputs](research/local-qwen.md) or a download. Omit `DAYMARK_QWEN=1` on both commands for a build without the helper.

```sh
DAYMARK_QWEN=1 scripts/package.sh
DAYMARK_QWEN=1 scripts/check-package.sh
scripts/package-changes.sh
scripts/package-delivery.sh
python3 -B scripts/local-handoff.py --ideas .audit
python3 -B scripts/verify-transfer.py dist/Daymark-Transfer.zip --commit "$(git rev-parse HEAD)"
```

The [builder](../scripts/local-handoff.py) uses committed source and the local main branch. It generates the offline Memory replay and a fresh six-job capacity example. From the selected notes folder it takes only `Ideas.md` and the `ideation-NN.md` documents linked directly from that index. An unlinked draft stays in the original folder. Review the index and every linked document before making a transfer. The [verifier](../scripts/verify-transfer.py) checks file hashes, restores a temporary clone, runs Git integrity checks and compares the source and skills with the restored commit. It verifies file contents and executable flags. Use a trusted local build. Neither a checksum nor a Git bundle certifies the publisher or proves a binary was built from the corresponding source.
