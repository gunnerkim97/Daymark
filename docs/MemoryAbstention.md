# When the quote is right and the answer is missing

“The velvet curtain repair consumed eleven metres of red braid.” Both the length and price questions produced this same evidence. Only the length is known.

Check **what the passage establishes**. Match the subject, action, time and requested detail. A denial can answer a yes-or-no question. When sources disagree, show both and leave the conclusion open.

## An independent set of questions

The [theatre tour fixture](../scripts/memory/abstention.json) pairs 18 English and 18 Korean questions with harder follow-ups. Its 62 synthetic notes, questions and required passages were frozen before scoring, independently of the [earlier validation study](MemoryValidation.md). This measures retrieval. No language or embedding model ran.

Both [Memory tools](MemoryTools.md) received 36 answerable questions, 32 with no eligible answer and four asking for certainty despite conflicting sources. Each request used two hops, up to six numbered rows and a budget of 500 estimated tokens.

| Measure | Retrieve | Session start |
| --- | ---: | ---: |
| First row contains a required passage | 30/36 | 30/36 |
| All required passages present | 34/36 | 34/36 |
| Distinct required passages recovered | 40/42 | 40/42 |
| Total rows on answerable questions | 113 | 216 |
| Empty responses on unknowns | 6/32 | 0/32 |
| Unknowns showing a related passage from the pair | 22/32 | 22/32 |
| Total rows on unknowns | 71 | 192 |
| Both accounts shown with a conflict warning | 4/4 | 4/4 |

Each passage earns credit once if the displayed claim or quote contains the full text and its citation resolves to the required note. Related passages include the answerable partner’s evidence and designated decoys. Session start deliberately includes project history.

Both tools covered 17 of 18 answerable questions in each language. The two misses required translation. Both tools preserved all four explicit denials, including the negation flag.

A second check compared SHA-256 digests of the UTF-8 context within each pair, excluding receipts and timing data. Across four replays, **14–16 of 32 unknown questions** received the same text as their fully supported partner. Some rankings varied across fresh workspaces and query orders.

## Two retries worth trying

A separate follow-up revisited six examples after scoring.

- **Look up an identifier by itself.** A full question about the missing case `WA-704C` surfaced the camel in `WA-704`. [Standalone code matching](MemoryValidation.md#keeping-identifiers-whole-in-the-rust-index) found the correct single note for each of four existing codes and returned zero rows for all four missing ones.
- **Try the exact name.** Asking `꽃구름극장은 자동 커튼을 사용하나요?` put a positive report about 밤구름극장 first. Searching just `꽃구름극장` moved the correct denial from second to first. The same happened for 새벽합창단 and 아침합창단. Check the original Korean wording either way.

## Scope and stale citations

A saved grant allowed one of two projects. The other project held four tempting answers. Two more were tagged private. The runner then tagged two eligible notes private, moved two to a task outside the grant and repeated those four questions. All [eight old citation positions](MemoryCitations.md) became unavailable. Direct lookups with old claim revisions failed, receipt checks recorded the gaps and reuse dropped those positions.

All 640 scored result rows per run passed source ID, title, field, quotation, digest, trust, project and conflict checks. No restricted marker appeared in the checked Memory responses.

## Repeat locally

Point [the Python 3 runner](../scripts/memory/abstention.py) at a trusted build. It creates a temporary workspace, inserts one permission record, uses the CLI for all project, task, note and Memory operations and removes the workspace on exit.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
python3 -B scripts/memory/abstention.py "$DM"
python3 -B scripts/memory/abstention.py "$DM" --reverse
python3 -B scripts/memory/abstention.py "$DM" --retry
```

The first two runs emit JSON rows and summaries. `pairedPositions` marks passages required for the answerable partner. `--retry` runs the separate follow-up. Fixture SHA-256 is `0ea119ffaee258565ca960b3a4a2878af0e7e0c98a31c52127099dae7f662a51`. These observations used an arm64 debug CLI with embeddings off.
