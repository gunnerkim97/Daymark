# Compare two Memory exports

Which decision changed since the last proof? Open **Memory → Compare exports…** before turning Memory on, or choose **Manage memory → Compare exports…** when indexing is enabled. The same reader ships separately as **Daymark Changes**. Use the standalone viewer to inspect saved files without installing the full app. No account, database connection or model is needed.

![A decision about cover stock was replaced after the first proof](images/changes.png)

## Try a correction

1. Select **Try an example**. Two snapshots of a print project show six changes. Three relationships appear only in the later file, one appears only in the earlier file and two have revisions.
2. Open **Cover stock** under **Revised**. The original decision ended when the printer changed materials. Select **Replaced by** to read the reason. The fold cracked on the linen sample. Select **Back** to return to the original claim.
3. Choose **Foldout**. The later file has two supporting passages. Use **Show earlier text** to inspect the earlier passage and see which one was added.
4. Choose **Earlier only**. Select **Hide earlier text** to see what remains visible without the older words. Search excludes the hidden material. **Clear** forgets both file selections, the search and the navigation history.

The [sample](../Companions/Changes/Sample/) came from a disposable Daymark project. Choosing one personal file clears the example pair.

## Use your own snapshots

In [Memory](Memory.md) select one project. Choose **Manage memory → Export relationships…** and save the JSON Lines file in a private location. Repeat later with the same project and workspace. In the comparison, choose which file is **Earlier** and which is **Later**. You may select them in either order. The dates on the files do not determine the order.

| Filter | What it establishes |
| --- | --- |
| Changes | Relationships outside the unchanged group |
| Revised | Same project and claim IDs, with changes to wording, evidence, review, validity or other displayed fields |
| Later only | This exact relationship appears only in the later export |
| Earlier only | The earlier relationship may have been corrected, excluded, moved or removed |
| Unchanged | The decoded fields agree in both copies |

A new identifier can appear alongside an earlier-only relationship. Follow a replacement only when Daymark recorded the link. **Connected in the later file** follows shared entity IDs within that project. It skips common values such as the status Active. A connection alone cannot establish another fact.

![Reviewing two corrected claims in a compact dark window](images/changes-compact.png)

### Checking sources

Use **Technical details** to compare claim IDs, source records, revisions, recording dates and review state. After revealing earlier text, a changed quote highlights the span from its first difference through its last, preserving whole characters. The comparison pairs passages only at the same unambiguous source and location. If a location occurs more than once, review each passage. Each relationship can include up to 12 passages in the export. A change in that selection can hide an older source.

### Privacy and limits

- A JSON Lines file can contain readable private passages, rejected claims and outdated decisions. A later export can still contain historical text. Revoking access inside Daymark cannot erase earlier copies. Keep both files private.
- The viewer works from the files you choose. It cannot verify authorship, detect every edit, check current permissions or establish that two files came from the same workspace. When project sets differ, inspect the warning before interpreting counts.
- Each file must be a nonempty Daymark `.jsonl` export with up to 25,000 relationships, 48 MiB total and 1 MiB per line. Select a smaller project if necessary. Duplicate keys for a relationship in a project stop the comparison. Invalid input clears the comparison and keeps the other file selected.
- The comparison keeps no saved history. **Clear** and closing the sheet discard the in-memory view. macOS can retain ordinary file chooser history. The stand-alone viewer requests sandboxed read access to user-selected files. Its local signature is ad hoc.

## Reproduce the tests

Run `scripts/check-changes.sh` from a checkout on macOS with the [development toolchain](../README.md). It checks both time zones, the synthetic files, a fresh export through DaymarkCore and invisible native views. The separate packaging command is `scripts/package-changes.sh`. It builds both architectures, packages the examples, checks the signature after unzipping and writes a checksum next to the archive.

The model checks also ran on 40 remapped pairs with shuffled lines, escaped Korean and alternate line endings. In a separate scale check, comparing two 25,000-row files of 50,000,000 bytes each took about four to five seconds on a shared M1 Pro. This timing excludes rendering. A test with 25,000 shared status values prevented 24,999 unrelated neighbors from appearing on one row.
