# Mac Meaning search in English and Korean

15 December 2026 on Apple silicon with macOS 26.6.2

Daymark ranked the intended note first in **82 of 96 searches** and among the first four in **94 of 96**. When the intended note was absent, **all 16 searches still suggested another note**. Open the source before relying on a suggestion.

| Query → note | Target first | Target in first four | No suggestions with target present | Suggestions with target absent |
| --- | ---: | ---: | ---: | ---: |
| English → English | 24/24 | 24/24 | 0/24 | 4/4 |
| English → Korean | 19/24 | 22/24 | 0/24 | 4/4 |
| Korean → English | 23/24 | 24/24 | 0/24 | 4/4 |
| Korean → Korean | 16/24 | 24/24 | 0/24 | 4/4 |
| **Total** | **82/96** | **94/96** | **0/96** | **16/16** |

English questions against Korean notes produced both misses outside the first four. Korean questions against Korean notes had the lowest first-place accuracy, but all 24 targets appeared in the first four.

## What happens when the note is missing

After the podcast note was removed, the Korean query “목소리 녹음 때 메아리를 없앤 요령” returned a note about washing a red scarf first. The English question “When do kitchen taps run dry during maintenance” led to a note about a clogged fountain pen in both languages. None of the deleted notes reappeared.

These are the first suggestions for each removed target, using the [fixture IDs](../../scripts/embeddings/holdout.json). Each column shows the query language followed by the note language.

| Removed note | EN → EN | EN → KO | KO → EN | KO → KO |
| --- | --- | --- | --- | --- |
| cartons | sand | sand | ink | bird |
| podcast | coffee | stage | ink | laundry |
| plumbing | ink | ink | heating | aquarium |
| costume | laundry | loom | laundry | sand |

## What the test measures

The [24 original paraphrase pairs](../../scripts/embeddings/holdout.json) each supply one English and one Korean passage and a query in each language. The [Swift fixture](../../scripts/embeddings/MeaningHoldout.swift) creates two separate workspaces with 24 notes apiece. A neutral numeric title satisfies the Memory index’s requirement for a name. Each body contains only the original passage. The label and query stay out of the note.

Every query runs once against each workspace. The fixture compares the returned note IDs with the single designated target and records its first-place and top-four rank. Then it removes the same four notes in each workspace, refreshes the index and repeats those queries against the remaining 20 notes. A suggestion after deletion is a possible distraction. The test separately fails if a deleted or unknown ID appears, if a page is unavailable, or if a query changes the workspace version or logs a Memory receipt.

The [Mac service](../../Sources/DaymarkCore/Memory/MemoryGraphSearch.swift) uses the local Qwen3 Embedding 0.6B Q8_0 helper and the Rust index. This check calls `meaningSearch` with the Notes filter and a 12-record limit, bypassing the UI. The 96 positive lookups share 24 topics. The 16 absence checks share four topics. This small sample cannot estimate performance on a personal workspace, prove answer accuracy, or establish a safe similarity threshold.

## Repeat the check

Use an Apple silicon Mac with Xcode, Python 3.9 or newer, `sandbox-exec`, current arm64 debug DaymarkCore objects and a trusted [helper package](../research/local-qwen.md#build-the-worker). The [runner](../../scripts/embeddings/check-meaning-holdout.py) uses `dist/Daymark.app` and `.build/debug` by default. Supply the pinned weights from an existing local copy.

```sh
python3 -B scripts/embeddings/check-meaning-holdout.py \
  --weights .build/qwen/Qwen3-Embedding-0.6B-Q8_0.gguf
```

Use `--app` and `--core` for other build locations. Add `--json` to inspect every ranking by holdout ID. The runner verifies the fixture and model checksums, checks the package signature, then compiles the small fixture using the existing objects. Subprocesses run with network access denied and writes restricted to a temporary directory and the null device. The temporary home, databases, model copy and helper are removed on exit. Quality figures are measurements. Failed isolation, indexing or source checks stop the run.
