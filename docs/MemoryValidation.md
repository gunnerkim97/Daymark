# Can a briefing support a follow-up?

A volunteer asks for `RVX-71`, the van with the hydraulic lift. `RVX-71B` has the folding canopy. A search that quotes both faithfully can still send someone to the wrong van. This study scores the evidence that a person or a model actually receives.

## What changed

* A standalone ASCII label containing letters, digits and internal hyphens or underscores requires a complete spelling in the indexed text. Case and width folding still apply. A Korean particle can follow the label. A longer label that shares the prefix cannot substitute for a missing one. This check runs after candidate discovery. It cannot recover an item that never reached the candidate pool.
* Focused searches start with matching words, named entities and close semantic matches. A graph-only result needs a path back to one of these matches in the current eligible pool. Each step stays in the same project. Scalar values end a path. The automatically recorded task and project membership fields no longer connect all notes on a task during this check. An explicit seed still requests exploration. Task and category filters keep their broader search behavior.
* With no matching words or names, many similar vector scores can mean the search has little to go on. Proximity falls from 1.28 to zero as cosine distance from the strongest candidate grows by about 0.071. Search withholds the result if at least eight sources lie in the upper half of that range and at least half of the scored candidates have positive proximity. This heuristic can suppress a real group of similar records. A clear peak can still be wrong.
* A question naming both an entity and its relationship can disambiguate claims after an alias merge. English verbs with a final `s` also match their shorter form. In a handoff, a named topic and connected evidence get priority over general project history. Selecting a task gives it a separate boost. The receipt credits a name match only when the query supplied it.

The [ranking code](../Sources/DaymarkCore/Memory/MemoryRelevance.swift) runs on the bounded Rust shortlist after active dates, categories and session exclusions are applied. No new persistent index or permission is required.

## Method

The [development fixture](../scripts/memory/development.json) has 38 synthetic greenhouse notes and 30 questions. These examples guided the changes. The separate [validation fixture](../scripts/memory/validation.json) has 66 radio festival notes and 50 new questions. Its source IDs and expected spans were fixed before any development runs. The ranking code and scoring harness were frozen before scoring those 50 questions. The validation SHA-256 is `c9631e9258e993e6c50fa64818271e562377e3a90683b90d40ec4de6abfc8778`.

The project contains many notes linked to one task. The [runner](../scripts/memory/MemoryValidation.swift) merges selected aliases, rejects claims, supersedes an earlier account and deletes a note. Private tags in two languages, a source exclusion and another project create tempting but ineligible matches. Retrieval uses the tools role with a saved project restriction. Library Recall gets the identical query and a prefiltered list of 58 eligible notes. That gives Recall the benefit of the same access and review decisions. Each approach can return up to six results. Recall has no Memory briefing budget.

The validation questions cover exact phrases, near-identical codes, dates, people with the same name, aliases, paths through several documents, review history, paraphrases and translations. Forty questions have answers and require 49 source-and-span pairs. Ten have no supported answer in scope.

* **First** counts questions where the first row supplies at least one required pair. **Complete** requires every pair for that question. **Exact** additionally disallows extra rows.
* **Recall** counts distinct pairs recovered across answerable questions. **Precision** divides this count by all returned rows on those questions. A duplicate earns no further credit. The source ID must match, and the span must appear in the proof and in the displayed claim or quote.
* **Empty** counts unanswerable questions with zero returned rows. Extra rows on these questions are reported separately. Handoffs intentionally include project history, so a nonempty handoff can be useful even when it cannot answer a particular question.

## Held-out results

These tables describe the frozen comparison. The later stress check for crowded labels appears separately below. The standard Memory request uses two hops and a budget of 2,000 estimated tokens. First, complete and exact have 40 opportunities each. Recall has 49. Empty has 10.

| Search | First | Complete | Exact | Recall in 3 | Recall in 6 | Precision | Empty | Rows on unanswerable questions |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Library Recall | 10 | 12 | 9 | 13 | 13 | 13/18 | 10 | 0 |
| Memory text, earlier | 25 | 29 | 0 | 35 | 37 | 37/228 | 4 | 36 |
| Memory text, revised | 26 | 29 | 10 | 35 | 37 | 37/126 | 6 | 20 |
| Memory with Qwen, earlier | 34 | 37 | 0 | 42 | 45 | 45/240 | 0 | 60 |
| Memory with Qwen, revised | 34 | 36 | 9 | 42 | 45 | 45/146 | 3 | 39 |

**The main gain was less distracting material.** Text retained the same supporting pairs. Qwen gained the intermediate studio location for the Oriole Show question but still missed the required visitor badge. It lost the Korean passage about a wired cable for the English question about outdoor audio dropouts. That passage had ranked fifth and fell outside the semantic window. This left one fewer complete answer even though the overall count of supporting pairs stayed the same.

Both modes now return nothing for the absent labels `RVX-71B3` and `BX_724_B`. The annual equipment budget question still produces related material without the amount. A returned citation alone is insufficient evidence for a conclusion.

### Budgets, graph expansion and handoffs

The following rows use the revised ranker. Direct search turns off expansion. Compact uses 500 tokens and two hops. Deep uses 2,000 tokens and four hops. Handoff adds project history to a standard request. Token estimates are totals across all 50 queries, including those with no answer.

| Mode | Complete / 40 | Recall / 49 | Precision | Empty / 10 | Estimated tokens |
|---|---:|---:|---:|---:|---:|
| Text direct | 29 | 37 | 37/124 | 6 | 14,729 |
| Text compact | 28 | 35 | 35/116 | 6 | 13,944 |
| Text standard | 29 | 37 | 37/126 | 6 | 14,981 |
| Text deep | 29 | 37 | 37/126 | 6 | 14,981 |
| Text handoff | 30 | 39 | 39/221 | 2 | 25,685 |
| Qwen direct | 36 | 44 | 44/146 | 3 | 18,611 |
| Qwen compact | 36 | 44 | 44/133 | 3 | 17,027 |
| Qwen standard | 36 | 45 | 45/146 | 3 | 18,610 |
| Qwen deep | 36 | 45 | 45/146 | 3 | 18,610 |
| Qwen handoff | 35 | 44 | 44/221 | 2 | 25,399 |

Increasing depth from two to four brought no additional supporting pairs here. For the four linked-document questions, **handoffs** improved from 6 to 9 of 10 required spans in text mode and from 4 to 8 with Qwen. Ordinary search retained higher precision. Handoffs often return prior work even when the requested fact is absent.

### Fidelity and cost

Across the five revised configurations, all 838 text rows and 991 Qwen rows passed the source, scope, location and quote checks. The runner compares the displayed claim with its current fact, checks the cited source revision, verifies active status and replays each stored receipt byte for byte. These are repeated checks of delivered rows. They establish traceability only. The benchmark does not grade model-written answers or prove that an extracted relationship is true.

Each context is estimated as UTF-8 bytes divided by three, rounded up, including the evidence boundary and citation fields. Across 50 standard requests, text fell from 24,639 to 14,981 estimated tokens and Qwen from 28,239 to 18,610. The receipt baseline for the same project was 113,650. Separately, the local Qwen server counted 12,189 encoder prompt tokens in each full run, including indexing and all 250 queries. No generative model ran.

Two runs recovered the same credited sources per case. Ordering among some uncredited handoff rows varied. Standard retrieval times below are milliseconds per request for each run. They include query embedding when enabled and exclude receipt writes and verification. The large 95th-percentile swing on a shared machine makes a speed comparison unreliable.

| Search | Median, run 1 | 95th, run 1 | Median, run 2 | 95th, run 2 |
|---|---:|---:|---:|---:|
| Text, earlier | 9.35 | 12.05 | 12.23 | 18.49 |
| Text, revised | 11.28 | 24.39 | 6.05 | 12.14 |
| Qwen, earlier | 39.60 | 59.32 | 32.19 | 40.05 |
| Qwen, revised | 68.29 | 469.14 | 31.44 | 45.44 |

### Independent checks

On the greenhouse development examples, standard text retrieval retained 22/27 pairs while reducing answerable rows from 102 to 41. Qwen retained 27/27 and reduced rows from 132 to 53. Empty results on the eight unanswerable questions increased from six to seven in text and from zero to four with Qwen.

The earlier [bilingual benchmark](MemoryEvaluation.md) grades source IDs on 96 different questions. In paired release runs, Qwen kept 83 first and 94 top-three hits. It returned 170 rows instead of 288 and used 22,313 estimated tokens instead of 35,419. Text stayed at one first and two top-three hits. In the [100th session fixture](AgentMemory.md), both English and Korean prompts retained seven of seven standard outcomes and four of seven compact outcomes. These tasks use different scoring rules and should be read separately.

## Separate follow-up for crowded labels

After the validation run, an independent inventory check exposed a different failure. A standalone parent tag and many longer child tags share terms because the lexical index splits on hyphens and underscores. Short passages for the children filled a 36-row shortlist before the longer paragraph for the parent. The spelling check removed the wrong labels and left a false empty result.

If a standalone code fills its initial shortlist and there are no explicit exploration seeds, the revised search supplements the results with one lexical-only request in the same project. The union is capped at **500 distinct index hits** before existing session history, scope, active dates, review and matching rules are applied. Existing scores win for duplicate IDs. The extra request has no graph walk and makes no second embedding call. A regression test checks that private, excluded, rejected, deleted and neighboring-project notes stay out of both the result and its displayed evidence.

Run `JOBS=2 scripts/memory/labels.sh` to reproduce the [five-query study](../scripts/memory/LabelStudy.swift). Its 125 synthetic notes share one project task. There are 120 child tags. Each compact text query requests up to six rows. One warm-up precedes 21 measured requests per query. The timing excludes logging and verification.

Each cell shows the median and 95th percentile in milliseconds. The second pair ran in reverse order to expose some of the variability from other work on the Mac.

| Query | Earlier, run 1 | Supplement, run 1 | Earlier, run 2 | Supplement, run 2 |
|---|---:|---:|---:|---:|
| `CR-51` | 6.30 / 8.45 | 11.56 / 14.79 | 8.55 / 13.35 | 10.14 / 13.43 |
| `CR_51` | 5.79 / 8.49 | 10.62 / 15.01 | 6.85 / 12.96 | 10.32 / 12.39 |
| `CR-51-107` | 5.80 / 9.09 | 10.22 / 12.82 | 9.72 / 17.12 | 10.41 / 12.39 |
| `CR-51-133` | 5.83 / 8.12 | 9.95 / 14.58 | 5.91 / 11.89 | 10.57 / 15.45 |
| Who supplies Oak Room? | 6.36 / 9.32 | 5.40 / 7.97 | 10.15 / 29.54 | 7.68 / 15.61 |

Both parent tags went from a miss to the correct single source. Both versions returned the correct child tag, left the missing child empty and recovered all three linked sources for Oak Room. The supplement costs time on crowded labels. In a separate stress check with 640 children and the missing tag changed to `CR-51-997`, both parent tags again fell below the cap. Child and prose lookups still passed. This failure motivated the Rust index change below.

This change came after the benchmark freeze. The replay served as a regression check. The same pairs received credit on each of the 50 questions in each mode. Across 500 Memory requests all 1,829 rows passed the citation checks again. Handoff estimates changed slightly, to 25,679 for text and 25,401 with Qwen. The 96-query bilingual benchmark retained the same first and top-three counts.

### Keeping identifiers whole in the Rust index

Run `DAYMARK_LABEL_COUNT=2500 scripts/memory/labels.sh` for a larger family. Each lookup uses one warm-up and 21 timed requests. Every request enforces project scope and the compact budget. The driver also checks that the returned source set is stable and exactly matches the expected set.

| Sibling labels | Parent CR-51 p50 / p95 | Parent CR_51 p50 / p95 | Child CR-51-107 p50 / p95 | Correct source sets |
|---:|---:|---:|---:|---:|
| 120 | 5.26 / 5.77 ms | 5.23 / 5.65 ms | 5.07 / 7.66 ms | 5 of 5 |
| 640 | 5.54 / 6.30 ms | 5.45 / 6.48 ms | 5.56 / 6.35 ms | 5 of 5 |
| 2,500 | 7.13 / 9.75 ms | 7.23 / 8.50 ms | 7.37 / 8.06 ms | 5 of 5 |

The fifth and fourth checks cover a three-source question and an absent child (`CR-51-99999`). Both parents now remain discoverable among 2,500 siblings. The fixture measures exact source sets for these five requests only. Many records containing the *same* literal can still exceed the candidate budget.

## Reproduce

Run from the package root. The text mode uses no model. Both modes create a temporary SQLite database and a local index under `.build`. The Qwen option takes a trusted local llama-server executable and the [pinned Qwen3 embedding weights](Embeddings.md). The existing launcher checks the weights, starts its own offline loopback server on an assigned port and stops it afterward. It sends synthetic evidence and queries to that process. The benchmark requires a model result on every vector query.

```sh
JOBS=2 scripts/memory/validate.sh text
JOBS=2 scripts/memory/validate.sh qwen "$LLAMA_SERVER" "$GGUF"
```

Append `--development` to either command to use the greenhouse examples. Each `CASE` line gives the query, required IDs and returned IDs. A plus sign means that row contains the required span. The three numbers after a Memory predicate are its lexical, semantic and graph signals. For example, `r02+records` identifies a credited row from the second note.

The earlier ranker is commit `6995b39df748b94d58868c19891f40f2202506b5`. To repeat the paired comparison in a checkout containing this commit, bring just the benchmark files into a temporary copy of that tree.

```sh
previous="$(mktemp -d)"
git archive 6995b39df748b94d58868c19891f40f2202506b5 | tar -x -C "$previous"
for file in MemoryValidation.swift development.json validation.json validate.sh
do
    cp "scripts/memory/$file" "$previous/scripts/memory/"
done
(cd "$previous" && JOBS=2 scripts/memory/validate.sh text)
```

For the model comparison, repeat the final command with `qwen` and absolute paths to the same two files.

To reconstruct the frozen ranking comparison exactly, start with the earlier tree and benchmark files above. Overlay just the three ranking files from the initial ranking commit. This excludes unrelated changes made in parallel.

```sh
git archive 555431f8fec3905f947fb14c8df4ced5db29e87c \
    Sources/DaymarkCore/Memory/MemoryRanking.swift \
    Sources/DaymarkCore/Memory/MemoryRelevance.swift \
    Sources/DaymarkCore/Memory/MemoryRetrieve.swift | tar -x -C "$previous"
```

The separate label study also needs `LabelStudy.swift` and `labels.sh` in `scripts/memory/`. Copy them into the temporary checkout to measure the frozen ranker. Run the same command from the current checkout to test both the spelling check and the updated Rust index.

The comparisons used release builds, Apple Swift 6.3.2, Rust 1.100.1 and macOS 26.6.2 on an Apple M1 Pro. The optional model used llama.cpp b13265 and Qwen3-Embedding-0.6B Q8_0 with Metal. Shared machine load and caches influence timings. This is a small synthetic evaluation by the implementer. Further ranking changes need a fresh check set and human review of real retrieval quality.
