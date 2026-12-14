# Ask Memory

After a search, ask a question about one to eight excerpts. The original search can use the local text index and graph without a model. Answering uses a separate connection you choose in [Agents](Agents.md).

## Try it

1. In a permitted Library note, write “Min confirmed the new meeting room is the East Gallery.” Add a second paragraph about the previous room.
2. In **Memory → Search**, look for “meeting room”. Choose **Ask Memory**. The search terms become an editable question. Change it to “Where are we meeting?”
3. Check the paragraph you want to use. Passages retain their numbers from the search. A number may be missing if a result contains no usable excerpt within your budget.
4. Choose a connection, then **Review request**. Check its name, model and destination. **Message** contains the question, instructions and source data. **Passages** shows what each number refers to. **API body** shows the request body without credentials. For a signed-in client, **Client input** shows the arguments and standard input.
5. If that message should go to that destination, choose **Allow this request once** and **Send question**. You can stop waiting. An already delivered message cannot be recalled.
6. Compare the answer with the displayed quotes. Click a source title to inspect the original claim. To change the wording or passage selection, choose **Ask again**. This requires a new review.

## What counts as a citation

The connection must return JSON with a list of up to six points. A point must have one to three distinct source numbers. The quoted characters must match a continuous excerpt in the approved text byte for byte, including accents, punctuation and spelling. A fabricated number or a single invalid quote removes that entire point. A duplicate conclusion appears once. An empty list means the connection found insufficient information. Unreadable replies appear as an error.

An exact quote proves that those characters are present. It cannot establish whether the source is accurate, whether a shorter quote loses context or whether the conclusion follows. Read the original before acting. Inferences and conflicting claims remain labeled. Pending proposals, speculative associations and rejected claims are ineligible.

## What travels and what stays

Only the question and numbered excerpts, with their trust and conflict labels, go into the model instructions. A passage may itself contain personal information. Titles, locations, IDs and other search results are omitted unless they occur in the chosen text. No ordinary task attachments, previous messages or automatic agent briefing are appended. The quick credential screen recognizes common patterns and cannot find every secret.

The request is bound to the desktop workspace, source permissions, search receipt and selected connection. Daymark rechecks the original revisions, current claims, credentials destination and access immediately before dispatch and again before showing a reply. An edit, deletion, new conflict, exclusion or changed connection can invalidate the preview. The CLI and MCP cannot run this action.

Daymark records the connection, a generic status and reported usage in Agents. The question, passages, raw response, provider diagnostics and answer are excluded from the saved run. The original search still has its own [receipt](Memory.md#check-an-earlier-briefing). Closing the sheet clears the answer. A server or signed-in client may keep its own records, add context or charge its account. Confirm your account in the client before sending.

## Verification

Run `scripts/check-memory-answers.sh` for an isolated temporary workspace and a one-use HTTP listener on this Mac. It exercises the native controls in both appearances, compares the reviewed API body with the exact bytes received, and returns one supported point and one invented time. The check covers opening the cited claim, fresh consent and removing a source. The core tests also exercise mixed Korean and English quotes, revisions, concurrent removal during credential lookup, cancellation, multi-source points and malformed replies. These tests verify the adapter and safeguards. Answer quality depends on the selected model.
