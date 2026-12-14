# Compare dates on a claim

A print workshop lists three owners for an exhibition in March. Two have overlapping dates and a four-day stretch has no name at all. The usual conflict list covers today. **Compare dates** shows where the handoff was early, late or missing across a chosen range.

## On your Mac

1. Open **Memory** and choose an assertion in the timeline, search results, Atlas or a briefing. In **Evidence**, choose **Compare dates**.
2. Choose your first and last days. Both local days are included. The comparison initially shows 31 days around the selected claim’s start, end or recorded date. **Around today** recenters the same view.
3. Click a colored section. Its width represents elapsed time. The triangle marks your selection. The periods form one continuous strip. A very short period can be smaller than one screen pixel. Use **⌘←**, **⌘→** or the arrow buttons to reach every period. **Next gap** and **Next conflict** wrap to the first other match.
4. Read the exact local times under the strip. The start belongs to this period. The end belongs to the next one. Open a row to inspect its original sources, dates and review status. The number on the right is its citation count.
5. By default, the strip includes confirmed claims and source statements. Choose **Include unreviewed suggestions** to also consider inferences, proposals and possible links. Their labels stay visible. Rejected claims stay out.

| Period | Meaning |
| --- | --- |
| Gap | No included claim covers this period. A missing source or an excluded suggestion can also leave a gap. |
| One claim | One relationship covers the period. |
| Overlap | Several claims apply and the comparison found no direct disagreement. |
| Conflict | One claim affirms what another denies, or a single-valued predicate has two distinct affirmed values. Inspect the disputed labels to see which claims disagree. |

This uses **current evidence and current permissions**. A source added later can state that a choice began earlier. A withdrawn source cannot be recovered. Nothing here proves what a person or an agent knew on an earlier date.

When a claim has no effective start, the comparison uses the earliest recorded date among the currently displayed evidence preview, up to 12 records. An earlier source might exist outside that preview. Such rows carry the label **First shown record**. An open end runs up to the end of the chart. A correction can impose an earlier end. An end on or before the available start leaves no interval.

## Ask from a client

Use the [Memory tool preset](MemoryTools.md). Start with an authorized claim ID from a search or the timeline. The same subject ID, relationship and exact project define the comparison. Unassigned claims form their own group.

```sh
"$DM" memory intervals --fact "$FACT" --start 2026-03-01T00:00:00Z --end 2026-04-01T00:00:00Z
"$DM" memory intervals --fact "$FACT" --start 2026-03-01T00:00:00Z --end 2026-04-01T00:00:00Z \
  --snapshot "$SNAPSHOT" --at 2026-03-08T13:00:00Z
```

Use UTC timestamps with whole seconds and a trailing Z. The upper bound is exclusive. For local days convert each midnight separately. Days can contain 23 or 25 hours.

The first response has a list of periods with counts and coverage. Use the returned `snapshot` in follow-up requests. The optional `at` initially selects the matching period and changes the list to claim IDs, revisions, dates, trust and dispute flags. Ask for evidence with those IDs and revisions. Neither form sends excerpts. Use `nextOffset` as the next `offset` in the same request. A changed comparison requires starting over. Set `suggestions` to true explicitly to include unreviewed material and supply it again when paging.

The comparison queries one group through the catalog’s endpoint index. It stops above 256 relationships before filtering, since an omitted record could change the result. It removes endings before adding starts and counts each second of disagreement once, even if three or more claims conflict. It creates no briefing or session history and requests no embedding.

## Checks

Run `make check` and `scripts/check-memory-intervals.sh`. The generated fixtures cover adjacent clocks, three-way disagreement, same-value overlap, denied values, missing dates, rejection, deletion, scope changes and both MCP protocol versions.
