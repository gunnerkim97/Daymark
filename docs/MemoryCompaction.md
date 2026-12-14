# Memory edits and compaction

When you replace a note, Daymark must stop finding its old words and remove superseded evidence from the active index. The [workspace synchronizer](../Sources/DaymarkCore/Memory/MemoryService.swift) still requests a compact snapshot for a changed, previously indexed source. The change here is how Rust builds that snapshot. It can reuse the work it did when indexing unchanged text.

## What changed

Previously the engine gathered every live relationship, sorted those records and analyzed every document again. A single edit could mean running Unicode normalization, word splitting, Korean character pairing and frequency counting on hundreds of thousands of unchanged passages.

A new or changed relationship still gets the full [analysis](../MemoryEngine/src/lexical.rs) on entry. The [snapshot writer](../MemoryEngine/src/disk/merge.rs) can then combine sorted indexes directly.

1. Use the same visibility masks as search to identify surviving rows. Mark only the nodes, predicates and projects referenced by those rows.
2. Merge the sorted dictionaries and relationship IDs across frames. Translate local ordinals as each surviving item is emitted. Copy just its referenced bytes. Count tokens and relationship ends again, including a single adjacency entry per self-loop.
3. Walk the old posting lists for each word. Keep only live entries with their original frequencies and new ordinals. A word with no remaining hits disappears. One surviving input list already has the right project and relationship order. For sparse edits, insert the changed entries into that list from the end. Larger interleaved lists use a sort.
4. Rebuild adjacency and the per-project nearest-neighbor index using the surviving normalized vectors. Recompute centers and memberships so a withdrawn vector cannot influence later searches. No embedding provider is called.

The same writer handles explicit compaction and automatic full snapshots. In the latter case a pending batch participates in visibility resolution in memory, so a reader sees one generation change. The existing small-journal fold still retains the tombstones needed for its named snapshot.

## Compatibility and removal

New nonempty relationship frames start their text arena with the eight bytes `\0DMterm2`. Earlier frames started with a node ID, which must be nonempty and cannot contain NUL. The marker is covered by the payload checksum. It occupies unreferenced bytes, so earlier version 1 readers follow the same string offsets and can still read the result. The disk format and C interface stay at version 1.

If any frame with relationships lacks the current marker, compaction analyzes all live text once and writes a current snapshot. This covers unmarked older installations, later changes to the analyzer and mixed writers. Update both the Rust marker and [MemoryCatalog.lexicalVersion](../Sources/DaymarkCore/Memory/MemoryCatalog.swift) when changing indexed terms or document lengths. The Swift checkpoint decides when to request a term upgrade. The Rust marker decides when postings are reusable.

The [storage protocol](MemoryEngine.md#files-commits-and-recovery) remains in effect. An exclusive file lock covers selection and installation. A fresh private file is written, synced and renamed atomically. The directory is synced before retiring the previous journal. After a successful compact, the active snapshot contains only live rows and their derived indexes. No separate term cache, old log or staging file remains. Shared words and entities stay when another live source still uses them.

A raw `apply` can still leave suppressed bytes in older frames until `compact` succeeds. An interrupted installation can leave staging bytes or a superseded journal. Readers ignore uncommitted or superseded generations. The workspace checks the catalog generation before serving a result. Detached mappings, filesystem snapshots and independent copies can outlive the file names. Daymark cannot guarantee forensic erasure.

## Checks

[Column tests](../MemoryEngine/src/disk/merge/tests.rs) compare all fourteen columns byte for byte against full reanalysis after each of seventeen mixed batches. Other fixtures cover complete removal, vector width changing from zero, a reappearing ID, a pending checkpoint and an older analyzer that lacks a whole identifier posting.

[A C interface test](../MemoryEngine/tests/wire.rs) compares a compacted history with a fresh index of its final rows. It compares ordered results, scores and paths for identifiers, Korean and English searches, common terms, scoped hubs, conflicting claims, scalar boundaries, graph walks and vector neighbors. It checks that retired ID, text, term, dictionary and vector bytes leave the snapshot. Coordinates in these tests exercise indexing and geometry only.

A separate compatibility check used both release libraries in one process. The original writer created an unmarked snapshot. The new library compacted it, both clients made changes and each library compacted in turn. Both readers returned the same searches, paths and neighbors after each swap.

## Measurements

On an Apple M1 Pro with 16 GB of memory, the [workspace study](../scripts/memory/WorkspaceScale.swift) created 50,000 sources, 106,000 relationships and 94,829 nodes. Replacing one note changed one source and three relationships without a workspace rebuild. Synchronization after that save took **1.410 seconds** with the original engine at `e70e708` and **0.107 seconds** with the merge. Both runs verified that the withdrawn label no longer matched. Initial indexing took 63.943 and 63.693 seconds respectively. Each run generated its own UUIDs.

### Upgrading one workspace in place

A separate [matched study](../MemoryEngine/scripts/upgrade-study.sh) kept the same 50,000-source SQLite file, UUIDs, catalog and release Swift executable throughout. A copy would change the file identifier and trigger a workspace rebuild. Four successive processes used the original, new, original and new Rust libraries. Each made the same nine edits to one note, ending on its starting label. Each first edit with the new library encountered an unmarked snapshot. The remaining eight could reuse postings.

| Library in run order | First synchronization | Median of next eight |
| --- | ---: | ---: |
| Original | 1,021 ms | 982 ms |
| New | 1,063 ms | 105.5 ms |
| Original | 972 ms | 999.5 ms |
| New | 1,042 ms | 105.5 ms |

All 36 edits changed one source and three relationships without rebuilding the workspace. After each save the timer covered synchronization. Separate checks confirmed the previous label was gone and the new one pointed back to the same note. After each group the script checked the expected analyzer marker, absence of the retired label and removal of the journal and staging file. The first compaction of an older snapshot still pays the cost of full text analysis.

### Rust measurements

The [Rust measurement](../MemoryEngine/examples/edits.rs) uses the same synthetic English and Korean records on both engines. Each timed pass replaces one relationship, removes another, adds one, compacts immediately and opens the replacement for a checked statistics read. Separate queries verify the changed terms. The table reports medians over seven passes in milliseconds. Total includes apply, compaction and the first verified read. Peak resident memory covers the whole process including fixture construction.

| Relationships | Original compact | New compact | Original total | New total | Original peak MiB | New peak MiB |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 | 113.1 | 27.3 | 124.1 | 40.8 | 34 | 25 |
| 100,000 | 1,026.5 | 74.2 | 1,045.1 | 95.3 | 257 | 137 |
| 200,000 | 4,601.1 | 122.4 | 4,622.5 | 150.5 | 352 | 280 |

These release runs shared the machine with other work. The original 200,000-relationship passes varied from 2.77 to 6.08 seconds. A second pass ran the new engine first. Median totals at 100,000 relationships were 868.9 ms for the original and 97.5 ms for the new engine. At 200,000 they were 1,820.2 ms and 146.0 ms. The measurements identify the dominant cost in these runs. They do not establish a fixed speedup or an upper latency bound.

## Reproducing the checks

These commands use temporary synthetic data. Run them from the repository root with the Rust and Swift prerequisites from [the build guide](MemoryEngine.md#building-and-verifying).

```sh
source scripts/rust-environment.sh
export CARGO_TARGET_DIR="$PWD/.build/memory-rust"
export CARGO_BUILD_JOBS=2 JOBS=2
cargo test --manifest-path MemoryEngine/Cargo.toml --locked --release
MemoryEngine/scripts/benchmark.sh edits 10000
MemoryEngine/scripts/benchmark.sh edits 100000
MemoryEngine/scripts/benchmark.sh edits 200000
scripts/memory/study.sh scale 50000
```

To compare the previous implementation, unpack `git archive e70e708` in an isolated directory. Copy only [edits.rs](../MemoryEngine/examples/edits.rs) to its `MemoryEngine/examples` directory. Give that checkout its own Cargo target directory. Run `cargo run --manifest-path MemoryEngine/Cargo.toml --locked --release --example edits -- 100000` and the workspace study there.

### Reproducing the in-place upgrade

Use a local repository containing `e70e708`. The commands below build the two libraries separately and run the same reference Swift code with each. The script adapts a temporary copy of the reference workspace study. It uses a fresh fixture, keeps the database in place between processes and removes the fixture on exit.

```sh
(
    set -eu
    source scripts/rust-environment.sh
    export JOBS=2 CARGO_BUILD_JOBS=2
    here="$PWD"
    mkdir -p .build
    base="$(mktemp -d "$here/.build/upgrade-reference.XXXXXXXX")"
    trap 'rm -r -- "$base"' EXIT
    git archive e70e7088f7fd94e014da8087bc598881821a5227 | tar -x -C "$base"
    scripts/memory-library.sh "$(uname -m)" "$base/current.dylib"
    cd "$base"
    scripts/memory-library.sh "$(uname -m)" "$base/prior.dylib"
    "$here/MemoryEngine/scripts/upgrade-study.sh" "$base/prior.dylib" "$base/current.dylib"
)
```

### Larger workspace

The [million-source follow-up](MemoryEvaluation.md#a-second-million-source-run) observed one synchronization in 4.081 s with 2,120,000 relationships and no vectors. A full initial index took nearly two hours. Peak resident memory reached 2,748 MiB. That workload highlights the cost of rewriting a large snapshot even when only three facts change.

## Remaining costs

Compaction still reads the input columns, holds ordinal maps, builds new columns and writes a complete snapshot. Disk space must accommodate the old and new files together. The writer holds the lock through the sync. Work still grows with the number of relationships, postings and vector coordinates. Large projects with embeddings can spend substantial time rebuilding nearest-neighbor cells. The timings here cover text-only workloads.

A tombstone-only update would leave withdrawn bytes in reachable files. Independently replaceable partitions could reduce write volume, but would need atomic publication across partitions, a recovery plan for interrupted retirement and a migration path for existing readers. Reusing postings keeps the current single-snapshot commit and recovery behavior.
