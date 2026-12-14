# Review changes in a folder

Use a saved folder for a set of meeting notes, a research directory or the text files in a local source repository. For example, save 30 exhibition notes on Monday. On Friday, compare the folder once, inspect two rewritten captions and keep just the one that’s ready for the team.

## Save the first copies

1. Open **Memory settings** and select **Imported files**. To assign the folder to a project, also enable Projects and select it as a source. Check tool access, automatic briefings and any embedding destination first.
2. Go to **Memory → Sources → Folders**. Select **New folder…**, choose the project or **No project**, then **Choose folder…**. Pick one local folder with a stable name.
3. Select a row to read the complete text. A checkbox includes that file. **Select available** includes eligible files matching the current group and path filter. Click the selected count beside **Review…** to see every choice, including those hidden by the path filter. **Clear** removes all selections, including hidden results.
4. Choose **Review…** and inspect each action. Use **Back to files** for changes. Select **Save copies** or press **⌘Return** to approve the entire list together.

No files are selected in a fresh review. Nothing enters the workspace until the selection is saved. You can also start at **Import files → Save a folder…**. For a one-time import, use **Choose files or folders…** in that same window. Those copies stay independent. A previous file label alone cannot establish folder identity.

## Compare later

Choose **Compare…** beside the saved folder, then reselect the original directory. Daymark verifies the local folder identity before comparing the exact filename and subfolder spelling. You can move the original folder within the same volume if its identifier stays stable. A copy of that directory on another disk or a different folder with the same name cannot replace these records.

| Status | What you can do |
| --- | --- |
| Changed | Inspect **Changes**, **Saved** and **On disk**. Select the file to replace its saved text and keep the record ID. |
| New | Read the candidate. Selecting it adds a new copy to the same project. Earlier unselected files can appear here again. |
| Unchanged | The saved text and incoming UTF-8 bytes match. No update is needed. |
| Missing | The earlier path was absent during this inspection. Daymark keeps the saved copy. |
| Unchecked | An access issue, a filter or a scan limit prevents a reliable comparison. Make the file available locally and choose the folder again. |
| Ambiguous | Check for a rename, case change, alternative Unicode spelling, identical text or an existing separate copy. Resolve the conflict outside Daymark and reselect the folder. |

File rows show the candidate size in bytes, or the saved size when no candidate is available. Use **Issues** for items needing attention. In the scan details, click a status count to see just that group. **All files** restores the tabs. Press **⌘F** to find a filename or subfolder. Group counts follow the search.

Opening a row leaves its checkbox unchanged. **⌘[** and **⌘]** move through the visible files. **Escape** returns from a file or approval screen. Returning to the list brings the file you were checking back into view. Choosing the folder again discards the previous draft.

The line comparison preserves Unicode spelling, a UTF-8 byte order mark and line endings. Turn on **Spaces** to compare spaces, tabs and line endings. Repeated lines can have ambiguous positions. For a version above 2,000 lines or a line over 12 KiB, read both complete versions in pages.

### Check the old evidence

**Evidence** shows one literal saved quotation per visible relationship when available. **No exact match** means those exact words are absent from the candidate. **Words remain** means the same text occurs somewhere in the candidate. The first matching line on disk can differ from the saved location. Check the surrounding words and any repeated passages before relying on the earlier meaning.

The review uses only the authorized source inspector. It does not send candidates to a provider or record a search. Replacing a file changes its revision. Old citations are rechecked before use, and [briefing history](Memory.md#check-an-earlier-briefing) omits stale excerpts. An independent source may still support the same claim.

## Limits and privacy

- Each inspection covers up to 120 readable UTF-8 files, 6 MB of attempted text reads, 2 MB per file, 4,000 directory entries and 16 levels. Relative names, including the top folder name, must fit in 1,024 UTF-8 bytes. Each saved collection holds up to 120 files and 6 MB. Missing copies continue to count toward those limits.
- A **Partial scan** leaves unverified copies intact. Inspect the scan details to see skipped items. Narrow the selection by moving unrelated files elsewhere before comparing again. A separate smaller folder can be saved as its own collection.
- Common text and code formats are supported. The scan skips hidden items, package contents, generated directories, symbolic links, hard-linked files, cloud items, unsafe names and likely credentials. Files listed in `.gitignore` can still appear. Review every selected file for sensitive material, including names. Screening cannot identify every secret.
- The folder workflow never writes to original files. Saved copies include the top folder name and relative path, which may appear in authorized citations or exports. The collection also records member IDs, project assignment and one-way fingerprints of the folder and reviewed records. No absolute folder path, security bookmark or ongoing access is saved.
- The importer does not enable a source or grant an agent access. Existing Memory permissions govern saved text. Previously approved automatic server indexing can send new text to that server. Review the destination under **Embeddings** and [worker permissions](MemoryTools.md) before saving.
- An edited workspace or changed folder can invalidate the comparison. Daymark rereads each selected file, verifies the current access and uses one database transaction for the chosen copies. If verification fails, reopen the review. External programs remain free to change the folder after the check.

## Recover or remove copies

A [full database backup](Backups.md) preserves folder membership and file text. Workspace JSON leaves them out. After restoration, reselect the original local folder for future updates. A changed disk identity, renamed root or restored copy of the source directory can require a separate collection. The saved text remains available under the original permissions.

To remove a copy deliberately, use **Sources → Indexed → Delete copy…** or [Saved copies](Memory.md#remove-a-saved-copy). Replacing an individual file with **Replace copy…** detaches it from the folder. Deleting or detaching the last member removes the grouping. Neither operation deletes a file on disk. Earlier backups, copied passages, prior exports and provider records can remain.

## For contributors

[Folder traversal](../Sources/DaymarkCore/Memory/MemoryFolderWalk.swift) verifies each local path through directory descriptors. [Review and commit](../Sources/DaymarkCore/Memory/MemoryCollectionService.swift) reuse ordinary MemoryFile rows and the normal indexing pipeline. [Evidence checks](../Sources/DaymarkCore/Memory/MemoryCollectionEvidence.swift) use the existing source inspector. Existing command and tool permissions apply.

Run the [focused test cases](../Tests/DaymarkCoreTests/MemoryCollectionTests.swift) with the rest of the core suite. For offscreen native interaction checks, use a debug build and the Rust library. The test supplies a folder in the disposable preview workspace.

~~~sh
scripts/memory-library.sh
swift build -j 2
DAYMARK_EMPTY=1 DAYMARK_COLLECTION_CHECKS=1 SKIP_BUILD=1 scripts/preview.sh collection 1220 832
DAYMARK_EMPTY=1 DAYMARK_COLLECTION_CHECKS=1 SKIP_BUILD=1 DAYMARK_LAYOUT=horizontal DAYMARK_DARK=1 DAYMARK_LONG=1 scripts/preview.sh collection-small 610 555
~~~
