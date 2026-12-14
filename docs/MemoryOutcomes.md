# Review a worker’s outcomes

A printer asked a worker why the first stack of proofs smudged. The worker returns two suggestions. The first describes a failure in humid weather. The second is a plan to buy new paper. Agreeing with the observation need not commit anyone to the purchase.

## In Daymark

1. Open **Memory → Agent history**. Look for a session with a checklist. Select it, then choose **Review** beside **Worker outcomes**.
2. Read the category and the exact assertion. A **Starting point** is a line the worker identified in its original briefing. Click the line to inspect its evidence. The worker may have drawn a different conclusion.
3. Leave a row on **Later**, choose **Confirm** to make the claim eligible for future briefings or choose **Reject** to keep it out. **Evidence** lets you inspect the individual claim in more detail.
4. Check the totals beside **Save decisions**. Save applies the choices in one transaction. **Reset** clears unsaved selections. Closing the sheet discards them.

A changed, unavailable or disputed starting point blocks group confirmation. A negated or conflicting outcome also requires a separate inspection. An assertion combined from more than one source cannot be resolved from this group. A change while the sheet is open can invalidate the group. Reload and check it again. The general review list remains available for proposals whose session is no longer visible.

## For workers

Use a [Memory connection](MemoryTools.md) with proposal access, an authorized project and **Memory entries** enabled. Begin with `session_start`. When finishing, send at most one short outcome per category. The following example assumes the first line of that session was about the paper stock.

```sh
"$DM" memory session_end --session "$RECEIPT_ID" --subject "Proof run" \
  --negative "The ink smeared in the humid room" \
  --prospective "Request a paper sample" --background negative=1
```

For MCP pass `"background": ["negative=1"]` alongside the same outcome fields. Use the **original one-based briefing positions**. The category must appear in this request. An optional link must identify a current, undisputed line in the same project at first close. Use a different line for each category if useful. Omitting links remains valid. Repeating the identical close is safe. Changing a link or an outcome after closing fails.

The worker never gains confirmation rights. Daymark stores the selected positions with the session close. It rechecks the underlying evidence before showing a starting point. The worker’s statement has its own source. A linked line adds no citation to it and contributes no corroboration. Avoid repeating sensitive source wording in the outcome because the new text is a separate record. Withdrawing a starting point can conceal its words while leaving the submitted outcome intact.

## Check locally

`MemoryOutcomeTests` covers partial choices, invalid links, revoked or expired evidence, conflicting decisions, combined observations and forgotten rows. `Tests/CLI/memory.py` exercises both MCP revisions. Run `scripts/check-memory-outcomes.sh` for native interaction checks in an isolated workspace.
