# Can a second language recover a missed answer?

Open [Memory replay](MemoryReplay.md) to explore the rankings and compare the actual note bodies offline.

Asked in Korean if a gardening show needed an audience, local Qwen ranked a cooking show’s requirement first. The translated question *Does the gardening show require a live audience?* put the correct denial first. The cooking show still came second. **Check the subject before relying on the quotation.**

The [earlier retry](MemoryAbstention.md#another-project) borrowed words from the source. This time a separate agent saw only the 36 unique questions, shuffled and stripped of labels. It translated each once between English and Korean without seeing notes, answers or retrieval results. Four questions repeat after access changes. The [38 synthetic notes and questions](../scripts/memory/radio.json) and [translations](../scripts/memory/radio-translations.json) are frozen. Daymark does not automatically translate searches.

## Coverage and extra reading

The packaged client ran text and graph search with embeddings off and again with local Qwen3 Embedding 0.6B Q8_0. Each comparison used matching source IDs and revisions. **Retrieve** and **Session start** agreed on the first three measures. A complete question had every required quotation visible and verified against its source.

| Search | Quotes found | Complete | Required quote first |
| --- | ---: | ---: | ---: |
| Text, original | 4/24 | 2/20 | 2/20 |
| Qwen, original | 23/24 | 19/20 | 17/20 |
| Translation alone, either setting | 22/24 | 18/20 | 19/20 |
| Both languages, either setting | 24/24 | 20/20 | Separate rankings |

The two incomplete translations each needed a chain of two notes in different languages. For example, the Korean translation found which crew held the orange cable. The original English question found where the crew kept its gear.

Each call allowed two hops, six rows and 500 estimated tokens. Searching both languages used two calls. Each required quotation earned credit once. The row counts include repeats.

| Retrieve | Rows on 20 answerable questions | Rows on 18 unknowns | Unknowns with no rows |
| --- | ---: | ---: | ---: |
| Text, original | 40 | 19 | 9/18 |
| Text, translation | 56 | 33 | 1/18 |
| Text, both | 96 | 52 | 1/18 |
| Qwen, original | 66 | 61–68 | 0–1/18 |
| Qwen, translation | 56 | 47 | 0/18 |
| Qwen, both | 122 | 108–115 | 0/18 |

For the 18 unsupported questions in their original language, Qwen returned 61 rows and one empty response with MCP 2025-11-25. MCP 2026-07-28 produced 68 rows and no empty responses. The replays used fresh workspaces, so differences cannot be attributed to the protocol alone. Session start includes project history. It returned 120 rows on answerable questions and 108 on unknowns per language in every run.

For translated questions, Retrieve gave **identical context** to the answerable partner on 8 of 18 unknowns with text and 9 of 18 with Qwen. For example, the gardening notes say whether an audience is required. They never name the host. Two further questions asked for certainty despite conflicting evidence. Both tools showed both sides on each translated question. No generated answers were graded.

## Scope and replay

Across the two replays, 2,759 scored rows passed source and citation checks. No restricted marker appeared in the checked Memory responses. After two notes became private and two moved outside the project, all 64 tested citation positions became unavailable. These included translated receipts. When original text search missed a target, an exact probe supplied a receipt for the withdrawal test only.

On Apple silicon, follow the [paired test setup](MemoryAbstention.md#repeat-the-paired-tests) for the app, matching DaymarkCore objects and verified model. The [runner](../scripts/memory/abstention_qwen.py) uses temporary workspaces and denies network access.

```sh
core="$(swift build --show-bin-path)"
for version in 2025-11-25 2026-07-28
do
  python3 -B scripts/memory/abstention_qwen.py dist/Daymark.app "$MODEL" \
    --core "$core" --radio --translate --protocol "$version"
done
```
