# Proofs

Mark the exact part of a screenshot that needs work. When the design changes, open the original and the latest area together, then record your decision on the latest revision.

![A clipped date beside the complete date on a revised ticket](images/proofs.png)

## Try one review

1. Open **Proofs → New proof**. Choose a PNG or JPEG and give the screen a name. Set the image scale, language and appearance. For example, an image 1,220 pixels wide from a 610-point window uses 2×.
2. Drag a rectangle in either direction. You can also use **Add pin** and enter Left, Top, Width and Height in pixels. The origin is at the upper-left corner of the oriented image. Check the preview, add a title and describe the result you expect.
3. Choose **Link or create a task**. Pick an existing task or create an unscheduled one with the expected result in its notes. Undo checks whether the task or its links have changed.
4. Choose **Add revision** when a new image arrives. Check the language, appearance and layout before confirming. Both dimensions must represent the same size in points. For a new language, layout or theme, create a separate proof.
5. Select an issue from the list, a number on the image or a dashboard row. Compare the original crop with the current one. **Tight** shows the exact region. **Close** and **Context** expand both views together. **Wipe** slides the boundary between matching crops. If a control moved, choose **Move pin** and adjust its current rectangle.
6. Record **Accept** or **Still open**. The optional note belongs to that review. Completion remains a separate action on the linked task. Any newer revision requires another decision.

The picker above the image lets you inspect earlier revisions. The decision buttons always refer to the latest revision. Moving a pin retains its original location and the history of past verdicts. Each proof holds up to 250 issues and 50 revisions, with a combined 128 MB limit on its PNGs.

## Dashboard and search

**Verify** opens the first pin that needs another look on a newer revision. **Open** selects an issue marked on that revision or explicitly left open. Rows lead to their own proof and pin. Search by screen name or issue title using **⌘K**. Turn off Proofs in Settings to hide its navigation, search and widget. Disabling Tasks hides links to task details. Desktop switches leave command-line permissions unchanged.

## Prepare a request

In the page menu choose **Prepare review request**. Pick up to ten unresolved issues. Expected results are optional. Review the exact text and decide whether to select it for another tool or open a draft in Agents. Opening the composer makes no provider request. Check the destination, contents and potential charges before running it.

The request includes selected issue titles, IDs, pixel coordinates, the screen name, locale, appearance, dimensions, scale, revision ID and the SHA-256 of the local PNG. It leaves out the image, source path, linked tasks, verdict notes and unselected issues. An agent that only receives this text can reason about the report. A human checks the actual change.

## Command line

Run `daymarkctl proof list` for counts and current version metadata. Read a proof with `daymarkctl proof show --id ID`. Add `--expected true` for the expected results. Both commands accept `--offset` and `--limit`. To flag a region, copy the proof's `version` and the current revision's `id` from that response.

```sh
daymarkctl proof flag --id ID --ifVersion VERSION --revision REVISION \
  --x 62 --y 300 --width 245 --height 57 --title "Departure date is clipped" \
  --expected "Keep the full month visible."
```

The command accepts an existing task UUID with `--task`. A stale version, different revision or rectangle outside the image fails without modifying the proof. MCP exposes list and show in read-only mode. Flag requires write access. No Proofs tool returns image bytes, attaches a revision or accepts a fix.

## Local copies and backup

The desktop reads one selected PNG or JPEG up to 32 MB, 8,192 pixels on either side and 25 megapixels. It applies orientation and saves an sRGB PNG copy of up to 16 MB without the original filename, path or camera metadata. Text and other identifying details visible in the pixels remain visible in the copy. Keep sensitive screenshots private.

Use **Save backup** for a full local SQLite copy. The saved PNGs and review history are included in this unencrypted file. Proofs are excluded from Workspace JSON and the selective **Recover** workflow. Removing an issue leaves the images in place. **Delete proof** removes the proof, its reviews and all of its image records from the active workspace. This cannot be undone. Original files, linked tasks and earlier backups are unaffected.
