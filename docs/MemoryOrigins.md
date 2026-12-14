# Trace the source of a claim

A production checklist, a project summary and a meeting note can all repeat a printer’s estimate. Daymark keeps each citation. You can identify which records contain firsthand accounts and which ones copied another source.

## Try a small example

1. In Library, create three notes called **Print shop estimate**, **Planning meeting** and **Production checklist**. Give each one the sentence “The catalogue uses recycled paper.”
2. Enable Library as a source in Memory. Search for “recycled paper”. Open the claim that has three supporting records.
3. In **Evidence**, choose **Trace sources…**. Review an individual passage. Matching wording is a clue. It never labels a passage automatically.
4. On the estimate choose **Firsthand** if it came directly from the printer. On the meeting note choose **Copied from…**, select the estimate and confirm the link. On the checklist select the meeting note as its source.
5. Choose **Back to sources**. You should see three records, one firsthand record and no unresolved records. Choose **Save origins**. Close the editor without saving to discard a draft. To correct a saved label later, choose **Unknown** or select a different source and save again.

Use **⌘[** and **⌘]** while viewing a passage to step through the evidence. When a passage has direct sources, select a source to follow the trail. The number of distinct firsthand records counts a single original once, even when two separate paths lead to it.

## What affects a search

A record counts as firsthand only after you mark a passage as such. Several quotes in one record still count once. More than one reviewed firsthand record earns a small ranking bonus. The decision itself never raises trust, resolves a contradiction or confirms a proposed claim. A person may misidentify the origin. Check whether a second record is genuinely independent before labeling it.

No passage earns weight from repetition alone. If the original is unknown, label the copy if useful and leave the original unmarked. A path with a missing or unreviewed step remains unresolved. With several passages in one record, an unknown passage keeps that record in the unresolved column. A document containing an original passage and a second, unresolved one can appear in both counts.

Review up to 256 distinct passages per claim, with up to four direct sources per passage. The editor rejects cycles. For larger groups use the paged evidence list. Each review applies to one claim and the exact revisions of its passages. Editing a source can remove labels for its old quotations. Excluding a record hides connections that depend on it. An older decision can apply again if access is restored to the same evidence.

## Privacy and recovery

The local workspace stores a review version, the claim identifier and opaque identifiers for the chosen passages. It stores no second copy of the original quotation in the review. A full workspace backup includes these records. Rebuilding the derived index can recover their effects from the authorized sources. The ordinary portable task export omits them. Removing an entire workspace also removes its reviews.

Saving a draft checks both the current evidence and the latest review version. Other readers see the saved labels after a refresh. Clients cannot edit these decisions through MCP. Briefings can include a reviewed firsthand count. A changed count invalidates the earlier rendered context for that claim. The source list and the editor stay on the Mac.

Run `scripts/check-memory-origins.sh` to exercise the sheet with four synthetic notes. The core tests also cover two paths to the same root, conflicting updates, private notes, cycles, changes to a cited source and a review with eighteen records.
