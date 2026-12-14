# Check the brief

Use **Check the brief** to see whether a draft addresses an editor’s requests. Each row keeps the request, a selected passage and your own check separate. The **Outside brief** view helps you look for anything the draft added on its own.

## Try a portrait caption

1. Choose **New brief**, enter a name, then paste the following requirements.

   ~~~text
   Korean caption
   Photographer credit
   Link to the collection
   ~~~

2. Paste the working draft, then choose **Create brief**.

   ~~~text
   강가에서 보낸 하루.
   Photo by Mina Park.

   We will send every print by Friday.
   ~~~

3. Open **Korean caption**. Select the Korean text by dragging or with Shift and the arrow keys. Choose **Link selection**. Read the selected wording and choose **Check passage → Mark checked**. Return to the brief.
4. Select the credit and link it. Leave it for later review. The three counts now read **2 linked**, **1 checked** and **1 missing**.
5. Open **Missing**, choose **Link to the collection** and select **Draft a question**. The app proposes an English question or a Korean one for requirements in Hangul. Edit the wording. Saving keeps your question on this Mac. No message is sent.
6. Choose **Outside brief**. The Friday promise is visible there. If the editor really requested it, choose **Link to requirement** to add the request or link an existing missing one. Otherwise, revise the text.
7. Try **Edit draft**. Replace the first line with `바닷가에서 보낸 하루.` and choose **Review revision**. The credit can keep its link. The caption needs a fresh link and check.

| Count | What opens |
| --- | --- |
| Linked | Every requirement with a current passage, including checked items |
| Checked | Requirements you personally verified on this draft |
| Missing | Requirements without a current passage |
| Ready to check | Linked requirements awaiting a personal check |

## Work through a longer brief

Use one requirement per line. Numbered lists and common Markdown checkboxes are accepted. A pasted checkmark gives no approval. Each brief can contain 240 requirements after expansion. Each requirement uses a single line of up to 500 characters. Delivery names can contain 100 characters and titles 140. Unusually large encoded characters can hit byte limits earlier.

To apply the same checklist to four portraits, choose **Repeat for named deliveries** and enter each portrait name on its own line. Three requests now produce twelve rows. **All deliveries** shows each portrait in its own row with aligned counts. A passage linked to one portrait cannot cover a second portrait. A repeated line in the same delivery needs a different name or wording.

Open a row’s options to edit it, change the order, write a question or remove it. Reordering preserves the row and its check. Editing a requirement or its delivery name clears that link and reopens the check. A saved question stays with its row. Removing the row removes its question. **Unlink** removes the check with the passage link. **Reopen** clears the check and keeps the link.

| Keyboard action | Shortcut |
| --- | --- |
| Create a brief or review and save a draft | ⌘Return in the editor |
| Focus the selectable draft | ⌥⌘L |
| Refine a selection | Shift and arrow keys |
| Link a selection, then open its check | ⌘Return for each step |
| Confirm the separate personal check | ⌘Return in the review dialog |
| Previous or next requirement | ⌥⌘↑ or ⌥⌘↓ |
| Close a dialog | Escape |

## Understand a proposed passage

**Possible matches** looks at the current draft. It compares delivery names and shared words and recognizes a few patterns for credits, links and Korean text. Selecting a suggestion highlights that exact occurrence for inspection. You choose the wording you want to link.

The draft uses native text selection. A passage can cross paragraphs and use up to 4,800 UTF-16 units. Select complete characters. Multi-part selections are ignored. The app keeps the range, line numbers and a fingerprint, with a separate ID for each selection. It reads the selected range directly from the text view.

A repeating phrase needs you to check which occurrence you chose. A copy of the request can look like an answer. The copy warning compares wording after folding case, punctuation, spacing and character width. It cannot judge a paraphrase. Multiple requirements for one delivery can share a passage, which reopens any overlapping checks. A repeated, shared or copied passage requires a review note before you can mark it checked.

**Outside brief** shows unlinked sentence and line fragments. **Possible promises** narrows that list with English and Korean word patterns. The patterns can miss promises and flag neutral wording. They cannot detect a commitment entirely inside a selected passage. Read the draft and the full unlinked list before delivery.

## Consult private sources

**Writing room** links one saved section by manuscript ID, section ID and manuscript revision. Choose the manuscript and section, then review the text shown. The brief retains a reference, positions and fingerprints. The source remains in Writing room. Edits there require a fresh selection, even if only another section changed. Turning Writing room off, removing the source or excluding it hides its text and prevents existing links and checks from counting. You can choose a new draft even when the original section is unavailable. Text you enter into the brief, questions or personal notes remains there independently.

If [Memory](Memory.md) and Projects are enabled and you allow projects as Memory sources, open a missing requirement and choose **Look in Memory**. Select a project you can still access. Edit the proposed query and choose **Search project**. This request uses only local retrieval. Network embedding services, including loopback servers, are skipped. The workflow saves no Memory receipt, search text or copy of a passage. It never indexes the brief or sends a request to an agent.

The result shows the current supporting source and conflict labels. A unique literal match in the draft offers **Select in draft**. A repeated occurrence requires manual selection. A passage absent from the draft stays separate. Source permissions are rechecked before selection. No lookup can link or verify a requirement on its own.

## Change the draft and recover earlier work

Every saved draft change reopens **all** checks. When revising a local draft, a passage can keep its link only if the same exact text occurs once in both drafts, with identical wording on the surrounding lines it touches. A correction, a new repeated occurrence or a changed line requires a fresh selection. This also applies to visually equivalent Unicode stored with different code points. A switch to a new source clears all links.

Choose **Review revision** to see affected requirements before saving. Local drafts are limited to 120,000 UTF-16 units. **Keep a copy of the current draft** saves the old local text and applies the new version together. Leaving it off replaces the old text. Another editor’s intervening save prevents the change.

Open **Brief options → Versions** to save a named local version, compare changed lines, restore the text or delete the copy. A version contains the draft text only. Restoring it applies the same checks as a new edit. Linked sections use [Writing room’s versions](Writing.md). Deleting a brief removes its local text, links, checks, questions, retained versions and count permission. The original manuscript remains in place.

A [full SQLite backup](Backups.md) includes this private material. The portable JSON, CSV and selective recovery paths omit it. A backup may still contain text you deleted later. Keep backups private. Switching the module off hides its page and widgets and blocks access while preserving the work.

## Dashboard and tools

Try **Dashboard layouts → Check a draft**. Glance opens **Missing**. Standard and Wide let you select the counts for a brief or delivery. The **Ready to check** view opens a linked passage by name. Keep both views in Tall or Large, or split them into separate widgets.

Open **Brief options → Share counts** to review the exact three numbers. Granting access makes one snapshot available for 30 minutes to CLI and MCP clients with this read tool. Sharing another brief replaces the permission. The read tool accepts no arguments. It exposes three numbers, with no text, titles, dates or identifiers. The Agents module must be enabled. Clients can keep what they receive.

~~~sh
daymarkctl requirements status
~~~

The corresponding tool is `daymark_requirements_status`. Select **Revoke** to revoke immediately. Changes to that brief, the linked manuscript, workspace preferences or Memory permissions invalidate the snapshot. A disabled module blocks the tool, and enabling it again requires fresh sharing. A copied SQLite backup cannot reuse the original database file’s permission.

## Verify with disposable records

~~~sh
make check
scripts/check-brief-review.sh
DAYMARK_PAGES=briefReview,briefReviewDetail,briefReviewReader,briefReviewOutside scripts/preview.sh briefs 1220 832
DAYMARK_LONG=1 DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=briefReviewDetail,briefReviewMissing,briefReviewNew scripts/preview.sh brief-small 610 555
DAYMARK_PAGES=briefReviewGlance,briefReviewStandard,briefReviewWide,briefReviewTall,briefReviewLarge scripts/preview.sh brief-widgets 1220 832
scripts/benchmark-brief-review.sh
~~~

The study changes, reorders, duplicates and removes synthetic captions. Its comparison checks whether a phrase can still be found anywhere in the new text. It measures whether preserving a link would be safe on this fixture and times the stricter revision check. A separate set of short English and Korean sentences exercises the optional promise filter. Neither exercise measures the judgment or speed of a human editor.

### What the fixture caught

For each draft, one third of the original passages moved with identical lines. The other passages changed meaning, changed wording, appeared twice or disappeared. A literal search alone would also keep repeated wording and wording whose approval was withdrawn.

| Requirements | Draft length in UTF-16 units | Links safe to move | Extra links a literal search would keep | Links kept by Daymark | Checks reopened |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 6 | 2,381 | 2 | 2 | 2 | 6 |
| 24 | 9,527 | 8 | 8 | 8 | 24 |
| 120 | 47,639 | 40 | 40 | 40 | 120 |
| 240 | 95,279 | 80 | 80 | 80 | 240 |

The wording cues flagged 10 of 12 synthetic commitments and 2 of 12 neutral lines. They missed “You have my word.” and treated “No guarantee was offered.” as a possible promise. These examples helped develop the rules. They do not establish accuracy on other drafts. **Unlinked** still shows all 24 excerpts for manual review.
