# Check a delivered folder

Daymark Delivery compares a folder on this Mac with a list saved by the sender. It can spot a missing print instruction, a replacement cover file with the same name or an essay filed under a different path. It runs separately so the recipient can verify files without a Daymark installation or account.

![A print delivery has one changed Korean file, one new file, one missing item and a moved essay](images/delivery.png)

## Send a folder

1. Finish copying and editing. Make local copies of any cloud-only files.
2. Open **Daymark Delivery** and choose **Check folder…** or press **⌘O**. Review the visible file count, sizes and relative names. This scan reads each file to compute a SHA-256 checksum.
3. Choose **Save manifest…** or press **⌘S**. Pick a new JSON file outside the folder. The manifest describes the last completed scan. Press **⌘R** to check again if anything changed.
4. Keep that JSON private. It contains readable names, sizes and checksums. Share it with the intended recipient using a trusted channel.

## Receive a folder

Open the manifest with **⇧⌘O**. Use **Check folder…** to choose the unpacked folder. If you're checking [Daymark itself](AccountHandoff.md), choose **Daymark manifest.json** and **Delivery** before expanding the archives inside. Either input can come first.

| Result | What to inspect |
| --- | --- |
| Missing | An expected path has no matching visible file. Check whether a copy was omitted. |
| Changed | The path still exists but its bytes or length differ. Read both checksums in the inspector. |
| Moved | One unique file has the same length and digest at a new path. A copy followed by removal looks the same. |
| Added | The recipient has another path. It may be a new file or one of several similar copies. |
| Unchanged | The relative path, length and SHA-256 match. |

The comparison has one row per matched pair plus unpaired items, so it can show more rows than either folder has files. Duplicate content at several paths prevents automatic pairing of moves. Search either path of a moved item. The left column shows totals for the entire comparison. The heading shows the size of the current selection. Choose **Clear** to discard both inputs.

![The Moved filter finds a relocated essay by its new name](images/delivery-compact.png)

## What a match means

The scan covers regular files under visible relative paths. It skips hidden items and symbolic links. Empty directories, Finder tags, extended attributes, permissions and ownership are outside the comparison. A match cannot identify the sender or guarantee a file is safe. Get the manifest from someone you trust. Check again after edits or an interrupted transfer.

Paths use Unicode NFC. The reader rejects ambiguous case collisions, traversal, invalid manifests, unavailable files and detected changes during a read. The folder can still change after an individual file has been read. A scan supports up to 25,000 files, 100,000 entries and 64 levels. The JSON limit is 16 MiB. A relative path can use up to 1,024 UTF-8 bytes.

The standalone app has sandbox access to user-selected files for reading and saving. It reads the folder and writes a new manifest only when requested. It never moves, repairs or deletes your files. The app keeps no scan history. macOS may remember file chooser locations.

## Reproduce

Run `scripts/check-delivery.sh` on a Mac. It checks two time zones, creates disposable files and exercises the native interface offscreen. To build a universal local copy, use `scripts/package-delivery.sh`. The package checks both architectures and verifies the ad hoc signature again after extraction.

For a read-only check with the same Swift model, use a new build directory.

```sh
out="$(mktemp -d)"
swiftc -parse-as-library Companions/Delivery/{Model,Tests}.swift -o "$out/check"
"$out/check" check "Daymark manifest.json" Delivery
```

The last line expects the manifest and Delivery folder in the current directory. Use absolute paths to them if you're running it in the source checkout.
