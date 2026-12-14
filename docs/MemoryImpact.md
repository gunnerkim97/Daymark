# Which briefings used this claim?

Suppose a workshop switches paper after you’ve prepared several agent sessions. You want to know which sessions received the earlier recommendation in their context, what changed, and which ones you have checked. A receipt tracks what Daymark **prepared**. It cannot show whether a provider received it or acted on it.

## Review on the Mac

1. Open **Memory → Agent history → Session review**. Choose the project in Memory first to restrict the list. From a claim’s inspector, open its sessions to see just the briefings that selected that exact claim.
2. Compare the **Claims** and **Changed** columns. The total covers the entire briefing, even from a claim’s inspector. The position under the date tells you where that particular relationship appeared.
3. Choose a session. Check revised evidence, unresolved conflicts, replacement claims and unavailable lines. Expand unchanged evidence if you need the original context. Withdrawn evidence has no excerpt.
4. **Mark reviewed** acknowledges the displayed changes on this Mac. It sends nothing. Another correction invalidates the mark. **Reopen review** undoes it. Open windows check the current changes and any other review before saving.
5. **Needs review** filters this page. Choose **Older** to check previous pages, or **Newest** after a new session.

A new replacement has a distinct claim ID. To trace an earlier selection, start with the old relationship while it remains authorized. If a source has disappeared altogether, use the whole-session list. Ordinary searches are excluded. The review covers only sessions among the last 1,000 retained searches and briefings. Clearing or rebuilding the derived history also clears review marks.

## Read from a client

```sh
"$DM" memory impact --project "$PROJECT_ID" --limit 12
"$DM" memory impact --fact "$FACT_ID" --limit 1
"$DM" memory impact --fact "$FACT_ID" --after "$NEXT_RECEIPT_ID"
"$DM" memory changes --receipt "$RECEIPT_ID" --budget 500
```

Use the [Memory preset](MemoryTools.md) and the same fields on `daymark_memory_impact`. The default page has 12 sessions. The limit is 1 through 32. Continue with the optional `next` UUID as `after` in the same selection. Restart from the newest sessions if a cursor expires. Results are ordered by preparation time and then ID. A scoped client cannot read mixed or foreign receipts.

Each item has a receipt ID, preparation time, selected count, one-based matching positions and a list of changes. Positions are empty without a claim filter. Each change gives its original position, status and current conflict flag. Ask for `changes` on one receipt for current, budgeted text. The summary never returns query text, prior content, change fingerprints or the person’s review history.

## Implementation and checks

The inverse lookup uses the catalog’s retrieval table. The page rechecks the original lines against one authorized snapshot. A review stores a receipt ID, a random version and a digest of changed positions, statuses, dispute flags and available revised claims. Reopening replaces the version and clears the digest. A later review in another window cannot be overwritten by an older panel. A restored copy of the same change set can match its original digest.

Run `make check` for lookup, paging, corrections, disabled access, deletion and both MCP revisions. Run `scripts/check-memory-impact.sh` for the offscreen native flow. All fixtures use temporary workspaces.
