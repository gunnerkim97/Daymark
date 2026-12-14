# Search by example

A note about lunch on a train has two subjects. A nearby note about platforms might be a good match for the journey but a poor starting point for the menu. Choose the lunch note as A and a timetable as B. Daymark can now surface lunch plans that have little in common with the timetable.

![A comparison of installation and museum visit passages with separate scores for each example](images/memory-examples.png)

## On your Mac

1. Choose a project if you want to limit the search. Open **Memory → Atlas → Topics**. Two current claims need indexed text from the same model.
2. Choose **Passages** for the first cited excerpts or **Claims** for the relationship statements. Choose your starting point A and a second point B, then **More like A, less like B**.
3. Check the two excerpts at the top. The adjacent document buttons open evidence. The search extends beyond the current page and its filters. If you did not select a project, it includes all records permitted in Memory.
4. Change the ranking. The columns show each result’s original similarities to A and B alongside the score used to order it. Select a row to inspect its evidence. **Swap A and B** asks the reverse question. **⌘←** and **⌘→** move between pages.
5. Turn on the source filter to leave out rows that share a recorded source with either example. This checks all origins, including citations outside a shortened preview. Two separate records can still quote each other.

| Ranking | Score | When to try it |
| --- | --- | --- |
| Nearest A | A | See what the model thinks is closest to the first example. |
| Favor A over B | A − ½B | Reduce results that resemble a distracting topic. This is the default. |
| Most distinct | A − B | See where the examples diverge. This can rank a weaker match first. |

A and B are cosines from −1 to 1. They are not probabilities. Scores may be negative. Only candidates with positive similarity to A appear. A high score cannot establish a fact. Proposals, conflicting claims and negations keep their own labels. No new relationship or session record is written.

## For a client

With [read access](MemoryTools.md), use two visible fact IDs. Omit `--avoid` and the three contrast options for the original single-example behavior.

```sh
"$DM" memory similar --fact "$FIRST" --avoid "$SECOND" \
  --field passage --emphasis balanced --separate true --limit 8
```

The equivalent MCP tool is `daymark_memory_similar`. Fields are `passage` or `statement`. Emphasis is `nearest`, `balanced` or `distinct`. Each row includes its ID, revision, trust, conflict and source indicators, both cosines and the resulting score. Ask for `memory evidence` with that ID and revision to read the source. No raw text or vector is returned in the two-example list.

The project restriction applies to both examples and all candidates. Missing vectors, a retired example and denied access produce no results to inspect. Changing the embedding model can require reindexing. The panel checks the original revisions before showing either example again.

## How far does the search reach?

Rust searches for neighbors of A and of the normalized vector A − ½B. Each pass asks for up to 101 candidates. After deduplication the combined list contains at most 202 claims. The index may use an approximate search. Scores are exact cosine comparisons on the stored vectors for this list. Swift resolves the selected field for every row and excludes missing, inaccessible or stale representations. Changing the ranking keeps this same candidate list. Swapping examples runs a new search. A strong match outside both lists can be missed.

## Local measurement

Run `scripts/memory/study.sh examples` with Apple’s English contextual model installed. The study builds a temporary workspace with 48 single-topic sentences and 12 sentences that mention two topics each. Each mixed sentence is used twice, with one of its two topics as the distraction each time. The other mixed sentences remain eligible and count as misses. The fixture and labels are in [ExampleStudy.swift](../scripts/memory/ExampleStudy.swift).

On the development Mac the first run produced the following results. Performance on personal material can differ from these small synthetic examples.

| Ranking | Desired topic first, out of 24 | Desired in first three, out of 72 | Distracting topic in first three, out of 72 |
| --- | ---: | ---: | ---: |
| Nearest A | 13 | 29 | 19 |
| Favor A over B | 21 | 47 | 6 |
| Most distinct | 17 | 46 | 1 |

The reference calculation separately pooled and normalized the original Apple token vectors. The largest absolute difference across 2,784 cosines was below 0.00000018. The CLI and both MCP versions returned the same three IDs and scores as Swift on all six transport checks. The run used Apple model `5C45D94E-BAB4-4927-94B6-8B5745C46289` and a debug Daymark Core build. The script builds release binaries for repeat measurements.
