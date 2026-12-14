# Check how two names are connected

Open **Memory → Find a path**. Choose a starting name and a destination. Ambiguous names appear separately. The swap button reverses the question. Use **Direct only** for a single link or allow up to 2, 4, 8 or 16 links.

Suppose one worker proposed using cobalt for an exhibition. The approved gallery proofs and the workshop edition also use cobalt. Searching all claims can find the worker’s direct proposal. Select **Filters → Sourced** and **Follow arrows forward only** to look for a route through the prints. If the gallery proofs and workshop edition come from separate records, **Compare paths** can show both routes.

## Read the result

| Control | What it permits |
| --- | --- |
| All current | Active claims including proposals, denials and conflicting accounts. Review their labels. |
| Sourced | Source statements and confirmed claims with evidence. Excludes denials and currently disputed links. |
| Confirmed | Every step must be confirmed, supported and undisputed. Denials are excluded. |
| Follow arrows forward only | Traverse from each subject to its object. Otherwise upward arrows mark steps followed backward. |
| Compare paths | Keep the first result and seek the shortest eligible second path with no shared claims or underlying records. |

Select either row of a comparison to read its full chain. Choose a claim for its original wording, sources and review controls. Choose **Timeline** on a name to see it through time. These paths connect names. They cannot establish an additional direct relationship between the endpoints.

The second search excludes every relationship in the first path and all observations behind its claims. Two entries quoting the same note overlap, even if they cite different lines. Only twelve records may appear in a claim preview. The comparison considers the full evidence set, including the originating record and any cited source. It can reuse names between the two endpoints. Two separate documents may still be copies. Use [source origins](MemoryOrigins.md) to investigate where evidence came from.

## Interpret a missing path

The project and granted sources apply before traversal. A different setting, maximum length or direction may produce a different result. A second path is sought around the chosen first path. Daymark does not search every possible pair of paths. If a pair exists only by changing the first result, this comparison can miss it.

The Rust engine performs breadth-first search over the current mapped graph. It applies direction and excluded IDs before marking the next name visited. Parallel edges remain eligible. Scalar values cannot act as intermediate hubs. The desktop verifies the candidate route and its conflicts against the authorized catalog, excludes failing relationships and repeats the search. Removing only disallowed links preserves the shortest valid answer. A validity transition during the search requires a fresh snapshot.

Each path allows 24 attempts. Comparing records can read up to 16,384 observations across both paths. Hitting either limit reports an incomplete search. Rust also stops a single traversal after two million edge visits and asks for a narrower project. None of these outcomes claims two names are disconnected.

## For connected clients

Use [Memory tools](MemoryTools.md) to get entity IDs, then request the route. The same fields work with `daymark_memory_path` through MCP.

```sh
daymarkctl memory path --start "$a" --end "$b" --hops 8 \
  --trust sourced --forward true --alternate true
```

Omitting all three new options preserves the original response. With any option present, `state` is `found`, `noMatch` or `limited`. The `items` retain the original subject, object, trust, revision and evidence references. The `reversed` and `contested` flags describe this traversal. The `skipped` count includes links rejected while rechecking the path. The second search omits the first path’s edges from that count. If requested and the first path was found, `alternate` carries its own state, count and items. A scope or work-limit error is distinct from an empty response.

## Reproduce

Run `make check` for Rust direction and exclusion behavior, strict project scope, alternate sources hidden beyond the first twelve, temporal boundaries, rejections, conflict handling, CLI and both MCP revisions. Run `scripts/check-memory-routes.sh` for the native offscreen rehearsal in English and Korean.
