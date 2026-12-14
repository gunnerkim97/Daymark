# Keep Daymark when you change accounts

Daymark runs without a work login. Changing a model account under the same macOS user leaves your workspace in place. Before losing access to a Mac or home folder, save these files somewhere private that you control.

| Keep | Purpose |
| --- | --- |
| Latest disk image and matching `.sha256` | Install the app |
| `Daymark.bundle` | Recover the committed project and Git history |
| `Daymark-source.zip` and the separate ideas archive | Read the source and development queue without Git |
| Personal backup and Workspace JSON, if you have records | Preserve private work separately |

Check `git status -sb` for edits made after the snapshot. Save those separately.

## Open a clean installation

On macOS 14 or newer, run `shasum -a 256 -c Daymark-*.dmg.sha256` in the folder containing the image and checksum. A match verifies the bytes. Use files from a trusted source.

Open the disk image and drag **Daymark** to **Applications**. The local build has an ad hoc signature and lacks Apple notarization. If macOS blocks it, build from reviewed source. A new macOS user starts with an empty workspace. Try **Help → Daymark Guide** or **Memory → Try Memory**.

## Move your work

Skip the transfer for an empty workspace. The default database lives at `~/Library/Application Support/Daymark/Daymark.sqlite`.

1. Finish timers and save drafts. Open **Settings → Data & tools → Backup & transfer → Transfer checklist**. Save a full backup and export Workspace JSON. Choose categories explicitly, including **Diary** if desired. Verify the JSON and keep its checksum.
2. On the new Mac, choose **Verify file → Compare** and check the transferred JSON. Review the import and confirm a project, its tasks and linked notes. [Recovery](Backups.md) adds only [portable categories](Portability.md). Full backups also hold settings, agent history and Memory approvals. Keep these unencrypted files private.
3. Keep original media separately. [Memory](Memory.md#keep-a-copy-or-recover) can rebuild its index from approved sources.

API keys stay in Keychain. Coding tools use their own sign-ins. Pause automated [routines](Routines.md) before switching accounts. Recheck [connections](Agents.md), [hooks](AgentHooks.md), [Memory access](AgentMemory.md) and macOS permissions before resuming. [Model weights](Embeddings.md) are separate downloads.

## Continue development

From the directory containing the bundle, clone into a new folder. The resulting `origin` points to the local bundle.

```sh
git clone --branch main Daymark.bundle Daymark
cd Daymark
git fsck --full --no-dangling
git status -sb
```

Read the latest [development log](Development.md) and [contributor instructions](../AGENTS.md). Install Swift 6 with the macOS SDK, Rust 1.89 or newer with Cargo, and Python 3. The first build needs cached Rust dependencies or network access. Run `make build`, `make check` and, in a logged-in Mac session, `scripts/check-ui.sh`. See [packaging](../README.md#build-from-source) for a universal disk image and optional Apple silicon helper.
