# Daymark memory engine

[MemoryEngine](../MemoryEngine) is a Rust library for searching **already authorized** relationships on the local Mac. The library runs in process behind a small [C interface](../MemoryEngine/include/daymark_memory.h). A workspace can use the engine without a network connection, a separate server or a model. Without provider vectors it performs lexical and graph retrieval only.

The index is a replaceable projection. Swift and SQLite retain source records, entity identities, revisions, evidence locations, time bounds, model metadata, corrections and permissions. Rust stores the pieces needed for ranking and returns candidate relationship IDs. Resolve those IDs against the current authorized source state before displaying a result, constructing a citation or briefing an agent. For design rationale, the comparison with other engines and the retrieval experiments, see [research notes](research/rust-memory.md).

| I want to… | Start here |
| --- | --- |
| Add a data source | [Trust boundaries](#data-and-trust-boundaries) and [extension guidance](#extending-this-projection) |
| Call the library | [C ABI](#c-abi-version-1) and [ranking behavior](#how-a-query-runs) |
| Rebuild or repair an index | [Files, commits and recovery](#files-commits-and-recovery) |
| Check the implementation | [Build and test commands](#building-and-verifying) and [measurements](#measurements-on-this-mac) |

## Data and trust boundaries

1. Choose a private, local index directory for one workspace, authorization scope and embedding space. The trusted Swift caller chooses its path. Exposing that path as a tool argument would let a client bypass workspace policy.
2. Project only material that this audience can read. Restrict the text, aliases, evidence, endpoints and **all** embedding inputs. A project filter can narrow an authorized collection. It cannot grant permission. With no project filter every visible relationship in that directory is eligible, including relationships with an empty project.
3. Give each independently retrievable assertion a stable, opaque ID. The directed subject and object are canonical entity IDs. Two assertions may share a predicate and both endpoints. Reuse an ID only to replace that same record. Store its retrievable words in `text`, including relevant aliases and evidence. Internal entity identifiers are not automatically tokenized.
4. Compare the model's identity, revision, normalization and field policy on every reuse. Swift owns those checks. Rust enforces a common dimension. A same-width model change still needs a complete rebuild. Withholding vectors is valid. Never supply a placeholder value for a missing embedding.
5. Apply a batch after the source transaction succeeds. Keep the corresponding revision or checkpoint in the authoritative store. A crash between the two writes requires checking the checkpoint and replaying or rebuilding. Verification of a candidate includes checking that the source is still visible, current and applicable to the requested date.
6. Treat a revoked permission as invalidating the affected projection. Stop using it until removed inputs and dependent representations, including shared summaries and vectors, have been withdrawn. For a changed grant, use a clean rebuild or a new private directory. Use `compact` after deletions to remove obsolete bytes from reachable index files.

The files contain **plaintext** text, identifiers and vectors. Keep them outside public exports and shared folders. Data backups and portable archives should carry the canonical records and policy needed to regenerate the projection. The index has no independent export or import format. Never import someone else's mapped files. File ownership and a checksum do not authenticate an untrusted index.

## C ABI version 1

Call `dm_memory_version()` and require `1`. Call `dm_memory_call` with one unchanged, NUL-terminated UTF-8 JSON object. Copy and decode the returned NUL-terminated UTF-8 JSON, then release it exactly once using `dm_memory_free` from the same loaded library. A null reply means the call failed. Keep the library loaded while calls or returned pointers are outstanding. Passing null to the free function is harmless.

Operations are synchronous. Dispatch file I/O, indexing, compaction and searching off the UI thread. Calls in different threads and processes may share a directory. Every successful response contains `"ok":true`. A rejected request returns `{"ok":false,"error":"…" }` with a bounded explanation. No result text goes to stdout. Omit absent fields. Use the schema as written, including lowercase operation names.

The following two requests illustrate an authorized source and a later query. Replace the illustrative absolute directory with an application-owned private directory. Submit the objects separately.

```json
{
  "root": "/private/path/to/project-index",
  "op": "apply",
  "upsert": [{
    "id": "fact-7",
    "subject": "entity-daymark",
    "predicate": "uses_storage",
    "object": "entity-sqlite",
    "project": "manual",
    "text": "Daymark uses SQLite so the archive can be read offline."
  }]
}
```

```json
{
  "root": "/private/path/to/project-index",
  "op": "search",
  "project": "manual",
  "query": "offline archive",
  "seeds": ["entity-daymark"],
  "hops": 2,
  "limit": 10
}
```

| Operation | Request fields beyond `root` and `op` | Response fields beyond `ok` |
| --- | --- | --- |
| `check_evidence` | No `root` required. Supply `question`, `claim`, one to eight `quotes` and optionally their corresponding `passages` in the same order. | `issues` lists hard mismatches, `cautions` lists weaker signals and `is_direct` means the normalized claim words appear consecutively in the quoted text with no flags. It does not establish that the claim answers the question. |
| `apply` | Optional `remove` array of edge IDs and `upsert` array of complete relationships. Removals run first. A matching upsert wins. Duplicate upsert IDs are rejected. | None. Replaying an identical transaction leaves the generation unchanged. |
| `stats` | None. Counts cover the authorized directory. | `edges`, `nodes`, `vectors`, `bytes`, `dimensions`, `generation`, `segments`, `journal_bytes`. Node counts cover distinct incident IDs. File bytes are current snapshot plus log lengths, including any incomplete tail. |
| `search` | Optional `query`, `vector`, `seeds`, `project`, `hops` from 0 to 4, `limit` from 1 to 500. Defaults are one hop and 20 results. | `hits` sorted by descending score. Each contains `id`, `score`, `lexical`, `semantic`, `graph`, `hops`. Direct matches have zero hops. A missing scoring signal is zero. |
| `path` | Required entity IDs `start` and `end`. Optional `project` and `hops` from 1 to 16, default 8. | `path` contains the shortest undirected sequence of relationship IDs found in range. It is empty for identical endpoints or no route. Look up original direction before explaining a route. |
| `neighbors` | Required relationship `id`, optional `project` and `limit` from 1 to 100, default 20. | `hits` excluding the origin. Score and semantic both report cosine. A missing, excluded or vectorless origin returns no hits. Relatedness carries no assertion of fact. |
| `examples` | Distinct `toward` and `away` fields each contain a relationship `id` and zero-based `slot` from 0 to 4. Optional `project` limits the search. | `agreement` is the cosine between origins when available. Each entry in `candidates` supplies a relationship `id` and paired `scores` for each available field in stored order. The [example search](MemoryExamples.md) ranks matching slots. |
| `project` | `fields` contains 1–160 different relationship IDs with one zero-based `slot` from 0 to 4 per ID. Optional `project` restricts the graph scope. | `ids` sorted by ID for visible fields, corresponding `points` in two dimensions, the packed lower triangle `cosines` and `retained` variation. [Topics](MemoryTopics.md) documents the geometry and its limits. |
| `compact` | None. | None. Flushes live rows into one replacement snapshot and retires the log. Preserves the embedding dimension. |
| `reset` | None. | None. Installs an empty snapshot and removes the journal and interrupted staging file. Allows a different embedding dimension. Leaves primary records untouched. |

Each relationship requires string fields `id`, `subject`, `predicate`, `object` and `text`. The optional `project` defaults to an empty string. Set `object_is_value` to true for a scalar endpoint such as an active status, amount or date. It defaults to false. The optional `vectors` is an array of zero to five provider-produced vectors, each containing 1–4,096 finite Float32 components with nonzero norm. Supply the same embedding space for each field and for the query. Rust normalizes each input once and stores normalized float32 values. Vectors are never returned over this ABI.

| Boundary | Limit |
| --- | --- |
| One JSON call | 64 MiB before the terminating NUL |
| Changes per apply | 100,000 total removals and upserts, up to 8,192 vectors |
| IDs, predicates and nonempty project names | 1–1,024 UTF-8 bytes without embedded NUL |
| Search text per relationship | 128 KiB |
| Query | 16 KiB, 128 distinct analyzed terms, 256 explicit entity IDs |
| Storage v1 | Little-endian. 16 GiB per mapped file, a 32-bit string offset space and 32-bit local ordinals. Practical capacity also depends on RAM and scratch disk during compaction. |

### Checking a proposed claim

```json
{
  "op": "check_evidence",
  "question": "몇 시에 시작하나요?",
  "claim": "오후 4시에 시작합니다.",
  "quotes": ["오후 3시에 시작합니다."],
  "passages": ["강연은 오후 3시에 시작합니다."]
}
```

This stateless operation runs before any index access. It accepts up to 8 KiB each for question and claim, and 16 KiB per quotation or passage. Text must be nonempty UTF-8 without embedded NUL. Supply full passages to catch a cropped denial or identifier. The caller remains responsible for checking authorization, revision, source trust and which passage the quotation came from. A hard issue blocks the point. A clear result still needs semantic review. See the [Rust checks](../MemoryEngine/src/evidence.rs), [Swift caller](../Sources/DaymarkCore/Memory/EvidenceBridge.swift) and [answer flow](MemoryAnswers.md).

## How a query runs

**Scope and visibility.** The engine first resolves the visible edges for the current generation. A directory can hold multiple projects. Posting lists and adjacency rows are grouped by project, and each project has independent document counts, token totals and vector cells. Matching ranges are selected before scoring or expanding. An excluded project contributes no IDF, visible degree or vector centroid. Deleted rows are suppressed even before compaction.

**Lexical retrieval.** The [analyzer](../MemoryEngine/src/lexical.rs) applies Unicode NFKC normalization, lowercase and script boundaries. It indexes the text and predicate. It adds adjacent character pairs to long Hangul, kana and selected CJK runs. Whole tokens longer than 320 UTF-8 bytes are skipped. Queries use distinct terms. English function words are filtered on queries with at least three terms when some content remains. An exact phrase search or a morphological Korean analyzer would be a different operation.

BM25 sums contributions using `k1 = 1.2`, `b = 0.75` and `ln((N + 1)/(df + 0.5))`. Statistics cover live, in-scope rows. A sparse accumulator handles rare terms. For dense queries the engine allocates one float64 score per physical edge of a frame. The ranking stage periodically trims to the best candidates to bound scratch space on common words.

**Semantic retrieval.** Each frame stores cosine inverted files with full float32 vectors. The [index builder](../MemoryEngine/src/ann.rs) chooses separated observations from bounded samples, splits on median projection and stores normalized centroids of the final cells. A project with at most 512 vectors in a frame has one exact cell. Larger groups split toward a maximum of 96 members, stopping at depth 11. For `c` cells and `k` requested candidates, it probes the smaller of `c` and `max(4, ceil(2.5 × sqrt(c)), 1 + ceil(5k / 48))`. It evaluates actual dot products in those cells. A removed or replaced vector forces a full search of its old project partition until reindexing, so a stale centroid cannot influence the search. This can be costly for a large, frequently edited project.

Search keeps positive cosines. Neighbor lookup permits negative values when applicable. The engine shortlists up to twice the requested candidate count and then checks **all** field pairs for those relationships, including fields in cells it did not probe. Each reported semantic match therefore uses the best pairwise cosine of that relationship. Approximate candidate selection can still skip a better relationship or return a different ordering after a merge. If exact nearest-neighbor recall is essential, use an independent exact check.

**Fusion and expansion.** Each signal contributes up to `clamp(2 × limit, 32, 512)` candidates. [Ranking](../MemoryEngine/src/query.rs) adds `21/(20 + rank)` for lexical rank and the same expression scaled by `0.45 + 0.55 × cosine` for positive semantic rank. Ranks start at one. Explicit seeds and the endpoints of up to 12 leading direct candidates activate adjacent relationships. Evidence from an edge's own endpoints cannot count that same edge as independent corroboration.

Activation weakens at heavily connected nodes. On mixed searches the destination's visible degree, capped at 128, discounts support from nonspecific neighbors. Each additional hop retains at most 82% of the prior signal. Independent support accumulates with saturation. The graph contribution to the combined score is `0.72 × graph`. Exact ties use relationship ID. The combined score is a ranking value, never a probability or a confidence judgment.

Literal values remain searchable. A path can begin or end at a literal, but shared dates and statuses cannot connect two otherwise unrelated records. Graph expansion follows this rule for both explicit seed names and automatically selected lexical or vector matches. A literal explicitly used as a seed still returns its incident claims. The v1 frame reserves the top bit of each bounded term count for this flag. Earlier frames read as ordinary entities. The Swift catalog fingerprint changes to reproject typed values from existing records without changing claim IDs, human review history or the C function signatures.

With no query or vector, seed expansion prioritizes nearer edges, then graph support. Without seeds it returns no results. Zero hops disables expansion. For each level, at most 512 frontier entities participate. A query inspects up to `max(24,000, 160 × limit)` visible incident edges, at most `max(1,024, 4 × limit)` per expanded node. A popular hub can therefore have unreturned neighbors. The separate path operation runs breadth-first search and returns an explicit error after two million visible edge visits. Neither traversal authorizes the statements along a route.

## Files, commits and recovery

The [on-disk format](../MemoryEngine/src/disk.rs) is private to this engine version. The directory has four reserved names.

| Relative file | Purpose |
| --- | --- |
| `daymark-v1.lock` | A stable inode used for shared reader and exclusive writer locks across all cooperating processes |
| `daymark-v1.snapshot` | One immutable indexed frame after compaction or reset |
| `daymark-v1.log` | Zero or more committed, independently searchable frames and possibly an interrupted suffix |
| `.daymark-v1.partial` | Temporary replacement file prepared before an atomic rename |

The engine creates missing directories with mode `0700` and files with mode `0600`, subject to the process umask. Use a private parent as well. The root must be absolute, owned by this user, an actual directory and free from group or world write bits. The log, lock and snapshot must be regular, single-link files owned by the user. Terminal symlinks are rejected. Only the library may write these files. Never modify or truncate a live map, replace a lock file, or put the index on a network share.

Each aligned frame starts with a generation, type, vector width, size, fourteen column ranges and a CRC-32 header check. The payload contains the UTF-8 arena, directed edge rows, node slots, adjacency ordinals, predicate and project dictionaries, lexicon and postings, normalized values and owners, vector centers, cells and members, then tombstone IDs. An edge row takes 44 bytes and a node slot 16 bytes before strings, postings, adjacency and vectors. Local node and predicate ordinals can change during compaction. Only the caller's string IDs are stable.

A commit footer repeats the size and generation and checks the header and payload. The writer flushes and syncs new data. Replacements are prepared on a fresh inode, synced, renamed in the same directory and followed by directory sync. Installing a snapshot precedes removal of the previous journal. A crash in that interval leaves old generations which replay ignores. The protocol supports recovery from interrupted process writes. It cannot guarantee survival of faulty storage, arbitrary external writes or hardware power loss.

[Storage](../MemoryEngine/src/store.rs) acquires shared locks for queries and an exclusive lock for changes. It retries contention for up to 12 seconds. A long rebuild can therefore cause a busy response and should be scheduled off the interactive path. For a fresh open, the library checks complete frames, including their checksums. In one process it caches read-only maps for up to four directories. Under the file lock it checks device, inode, length, modification time and change time before reusing a mapping. First access in a new CLI process can cost materially more than a warm call.

The [visibility overlay](../MemoryEngine/src/view.rs) tracks replaced or removed ordinals and derives live document counts, vector counts and incident node changes from the new frames. It consults the base via binary search. Queries borrow slices from mapped columns. They do not decode the workspace or build an object graph from every note.

When the next change encounters 64 segments, a short final journal record or a journal at least as large as the greater of 8 MiB and half the snapshot size, the writer merges data. With a valid snapshot and a small journal it can fold only the changes and their required tombstones into a new journal tied to the exact base generation. Larger merges and explicit `compact` build a fresh snapshot. They [merge current posting lists](MemoryCompaction.md) and recompute adjacency and vector cells. An older analyzer triggers full lexical analysis. Full compaction needs scratch memory and space for both generations. A successful `reset` removes the old reachable index data. Detached mappings in other processes and filesystem backups may outlive those names. The operation makes no claim of forensic erasure.

### Responding to failures

- A truncated final frame is ignored. Readers see the last complete generation. The next effective change or compaction writes a clean replacement. Replay the source checkpoint before relying on results.
- A complete damaged frame or generation mismatch fails verification. Guard the affected audience, reset the derived index and rebuild from current authorized records. Do not copy a stale log onto a different snapshot.
- After an I/O failure a transaction may already be durable. Retry with identical source IDs after checking free space and the canonical source revision. A timeout while waiting for the lock leaves the index untouched.
- For a future incompatible format, create a new private directory, repopulate, verify the expected source IDs and coverage, then switch the consuming caller. Existing application records need no Rust migration. The new index does not supersede ordinary workspace backup and restore.

## Building and verifying

From the repository root, use Rust 1.89 or newer, Apple command-line developer tools and the needed macOS targets. This development run used Rust 1.100.1. [The toolchain helper](../scripts/rust-environment.sh) recognizes a workspace-local rustup installation when Cargo is absent from the shell. The locked build needs the crate sources cached or available to Cargo.

```sh
source scripts/rust-environment.sh
export CARGO_TARGET_DIR="$PWD/.build/memory-rust"
export MACOSX_DEPLOYMENT_TARGET=14.0
cd MemoryEngine
cargo fmt --all --check
cargo clippy --locked --all-targets -- -D warnings
cargo test --locked --release
cargo build --locked --release
cargo build --locked --release --target aarch64-apple-darwin
cargo build --locked --release --target x86_64-apple-darwin
```

The native library is emitted as `$CARGO_TARGET_DIR/release/libdaymark_memory.dylib`. Explicit targets add their target directory before `release`. The install name is `@rpath/libdaymark_memory.dylib`. [The library builder](../scripts/memory-library.sh) remaps developer paths and checks each slice. [App packaging](../scripts/package.sh) combines them in `Contents/Frameworks`, copies the notices and signs the library. Do not load a library chosen by an agent request. After a dependency change, regenerate [the third-party notices](../MemoryEngine/THIRD_PARTY.txt) using `python3 scripts/notices.py` from the crate, review the grants and include the compiler distribution's `share/doc/rust/COPYRIGHT-library.html`.

The [wire tests](../MemoryEngine/tests/wire.rs) use only temporary directories and the exported C functions. They cover malformed requests, dimension changes, self-loops, multiple assertions, Korean input, project-local statistics, vector replacement, a large low-dimensional geometry test, removal and replay, compacted logs, simulated partial writes, corrupted data, file modes, threads and three separate client processes. Geometric vectors test arithmetic and ordering only. The semantic benchmark uses actual provider vectors.

### Reproducing measurements

From the repository root, set `CARGO_TARGET_DIR` as above and run any of these commands. The harness places new reports under `$CARGO_TARGET_DIR/measurements`. It leaves the checked-in reports unchanged.

```sh
MemoryEngine/scripts/benchmark.sh scale 10000
MemoryEngine/scripts/benchmark.sh scale 100000
MemoryEngine/scripts/benchmark.sh scale 1000000
MemoryEngine/scripts/benchmark.sh contention
MemoryEngine/scripts/benchmark.sh edits 100000
MemoryEngine/scripts/benchmark.sh quality
MemoryEngine/scripts/benchmark.sh associations
MemoryEngine/scripts/benchmark.sh unshared
MemoryEngine/scripts/benchmark.sh fields
MemoryEngine/scripts/benchmark.sh ann 10000
MemoryEngine/scripts/benchmark.sh ann 100000
```

The [scale](../MemoryEngine/examples/scale.rs) and [contention](../MemoryEngine/examples/contention.rs) workloads call the typed Rust API. The other workloads compile Swift, link DaymarkCore and exercise the C ABI. They require an installed [English sentence embedding](https://developer.apple.com/documentation/naturallanguage/nlembedding/sentenceembedding%28for%3A%29). Quality, ANN and the five-field test encode text. To use an existing Swift release build, set `DAYMARK_RELEASE_BIN` to its architecture-specific release directory. The default is an independent SwiftPM scratch path. The fixtures create no accounts and open no user workspace.

## Measurements on this Mac

Measured 14 December 2026 on Apple M1 Pro, 16 GB RAM, macOS 26.6.2. These are single release runs on a shared development machine. Results vary with processor load, filesystem cache, model revision and memory pressure.

### Graph and lexical scale

The corpus uses 24 projects and linked sequences of ten English and Korean work records. It contains no vectors. Ingest time includes synthetic row creation, 10,000-row batches, automatic merges and storage sync. Explicit final compaction is timed separately. A child process opens the compact snapshot for the first verified query. The OS file cache was not flushed. Peak resident use includes mapped pages and differs from heap size.

| Relationships | Index bytes | Ingest | Compact | First query | Peak writer RSS | Peak reader RSS |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [10,000](../MemoryEngine/benchmarks/scale-10000.json) | 3,524,976 | 0.07 s | 0.07 s | 0.63 ms | 20.5 MiB | 6.2 MiB |
| [100,000](../MemoryEngine/benchmarks/scale-100000.json) | 35,207,224 | 1.53 s | 0.65 s | 4.18 ms | 142.9 MiB | 37.0 MiB |
| [1,000,000](../MemoryEngine/benchmarks/scale-1000000.json) | 352,029,728 | 32.68 s | 7.73 s | 132.84 ms | 1,006.7 MiB | 346.7 MiB |

Each warm workload below ran 32 times. Times are median / 95th percentile in **microseconds**, including the interprocess lock. A rare lookup uses a unique filing key. The Korean query filters by project. The common word occurs across many projects. The replacement changes one existing row and syncs the commit.

| Rows | Rare term | Korean | Three hops | Four-edge path | Common term | Replacement |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 | 39 / 52 | 49 / 147 | 41 / 58 | 38 / 44 | 75 / 144 | 5,063 / 5,345 |
| 100,000 | 38 / 55 | 67 / 81 | 50 / 200 | 47 / 149 | 568 / 959 | 5,084 / 6,107 |
| 1,000,000 | 40 / 180 | 366 / 448 | 47 / 73 | 40 / 44 | 6,300 / 7,377 | 4,946 / 10,435 |

### Concurrent clients

The [contention run](../MemoryEngine/benchmarks/contention.json) starts with 99,998 background edges and a two-row revision. Three fresh reader processes check that both IDs come from the same nondecreasing revision. A fourth process replaces both rows in one transaction 64 times. Readers and writer each sleep one millisecond between calls. The first open takes place before the writer starts.

The original fixed six-millisecond lock retry often missed the gaps between commits. Readers observed only 12–13 distinct revisions and 95th percentile search times of 57–63 ms in that [first run](../MemoryEngine/benchmarks/contention-first.json). With shorter initial retries, jitter and backoff, all three saw all 65 revisions. Across that run and [three repeats](../MemoryEngine/benchmarks/contention-repeat.json), reader 95th percentiles ranged from 5.89 to 7.23 ms. All revision pairs stayed intact. This illustrates one burst pattern. Clients are guaranteed a coherent read under the lock and can skip intermediate generations.

### Candidate relevance

[Quality.swift](../MemoryEngine/benchmarks/Quality.swift) defines three separate synthetic collections, each queried in isolation. Each question has one labeled source. Precision at one and recall at one therefore equal the fraction of correct first results, counting empty responses as misses. The existing Swift `RecallSearch.find` received the same bodies as library notes with neutral titles. Rust received one relationship per body and no graph expansion. The English vector channel used the installed Apple sentence model revision 1, 512 dimensions. These collections are small enough for exact cosine. The [results](../MemoryEngine/benchmarks/quality-final.json) include every missed first-result label.

| Questions | Swift Recall first | BM25 first | Cosine first | Hybrid first | Hybrid top three | Hybrid top ten |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| English literal, development | 24/24 | 24/24 | 18/24 | 24/24 | 24/24 | 24/24 |
| English paraphrase, development | 0/24 | 1/24 | 6/24 | 6/24 | 10/24 | 16/24 |
| English literal, holdout | 24/24 | 24/24 | 15/24 | 24/24 | 24/24 | 24/24 |
| English paraphrase, holdout | 0/24 | 11/24 | 10/24 | 15/24 | 19/24 | 23/24 |
| Korean literal | 8/8 | 8/8 | — | — | — | — |
| Korean rewording with lexical overlap | 8/8 | 8/8 | — | — | — | — |

The holdout was fixed before choosing the final English function-word filter. It has greater lexical overlap than the hard development questions. Hybrid holdout precision and recall at one were 62.5%. Mean reciprocal rank at ten was 0.725. A [replay of the original Rust scoring](../MemoryEngine/benchmarks/quality-baseline.json) put 11 of the 24 holdout paraphrases first. On the harder set, hybrid and cosine both recovered only 25% at one. Cosine alone recovered two more labeled rows at ten. Retaining several candidates for verification is important.

The harness verifies that every returned legacy quote is a substring of the corresponding source and each Rust ID resolves to a fixture. A valid ID can still be irrelevant. These tests measure retrieval before citation drafting, temporal verification, context selection or generation. They make no claim about Korean semantic performance, generated citation accuracy or token savings. No LLM was called and no LLM token usage was measured.

### Cross-document associations

[Associations.swift](../MemoryEngine/benchmarks/Associations.swift) defines 48 dockets, 432 separate notes and four labeled sources for each rationale. The query names a docket found only in the anchor. An additional three links recover a requirement, its evidence and a follow-up. Dockets share administrative hubs in the first fixture. The second gives each docket its own staff and administrative nodes. Entity IDs and predicates are provided by the fixture. Both tests isolate graph retrieval from extraction quality.

The comparison walk restarts at the two matching endpoints, uses damping 0.85 for 40 steps and ranks edges by total incident transition flow after pinning the direct match. It is a small evaluation reference for personalized PageRank. The library uses bounded local activation. Precision at ten counts missing result slots as misses. Recall at ten divides relevant rows by four per docket. A complete case contains all four labeled source IDs among the ten candidates.

| Ranking | [Shared](../MemoryEngine/benchmarks/associations.json) precision / recall | Complete | [Case-specific](../MemoryEngine/benchmarks/unshared.json) precision / recall | Complete |
| --- | ---: | ---: | ---: | ---: |
| Legacy Recall or BM25 alone | 10.0% / 25.0% | 0/48 | 10.0% / 25.0% | 0/48 |
| BM25 with one hop | 20.0% / 50.0% | 0/48 | 20.0% / 50.0% | 0/48 |
| BM25 with three hops | 34.2% / 85.4% | 32/48 | 35.6% / 89.1% | 36/48 |
| Personalized PageRank reference | 27.5% / 68.8% | 12/48 | 37.7% / 94.3% | 37/48 |

Destination-degree weighting was selected on the shared-hub fixture. It helps avoid generic project links but can undervalue a popular destination. With only five candidate slots the three-hop walk recovered complete rationales for 24 shared cases and zero case-specific ones. When both exact endpoint IDs were supplied separately, shortest paths matched all four labeled IDs in order for all 48 cases in each fixture. That easier path task assumes the desired endpoints are already known.

### Nearest-neighbor fidelity

[Workload.swift](../MemoryEngine/benchmarks/Workload.swift) encodes synthetic work descriptions with Apple's installed English sentence embedding, revision 1. Each description combines a role, action, document type and time or place. A deterministic set of 64 query sentences omits the action. The corpus uses one genuine 512-dimensional vector per relationship, sent in batches of 256. The model never receives private notes.

For each probe, Swift computes dot products over the entire normalized matrix with Accelerate and sorts them. The benchmark compares that reference top ten with the IDs returned through Rust. It also checks the cosine of every returned item to within 0.00001. Top-ten overlap is the fraction of 640 exact neighbors recovered. The separate self test asks whether querying an indexed vector returns its own relationship first.

| Vectors | Top-ten overlap | Same first result | Self first | Rust search p50 / p95 | Full Swift dot and sort p50 | Query encoding p50 |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| [10,000](../MemoryEngine/benchmarks/ann-10000.json) | 97.19% | 62/64 | 63/64 | 1.11 / 1.22 ms | 1.44 ms | 5.86 ms |
| [100,000](../MemoryEngine/benchmarks/ann-100000.json) | 96.09% | 61/64 | 64/64 | 2.56 / 3.72 ms | 18.99 ms | 8.26 ms |

| Vectors | Index bytes | Encoding | Apply via Swift | Final compact | Peak process RSS |
| ---: | ---: | ---: | ---: | ---: | ---: |
| 10,000 | 23,084,656 | 51.26 s | 2.34 s | 0.08 s | 162.3 MiB |
| 100,000 | 232,595,872 | 676.01 s | 29.39 s | 1.49 s | 825.6 MiB |

The Rust timings include Swift request encoding, C dispatch and result decoding. The Swift reference pays for a full sort and is only one possible exact implementation. For small collections, a linear scan can be faster. An [early 1,024-vector trial](../MemoryEngine/benchmarks/ann-1024-first.json) measured 0.14 ms for Swift against 0.54 ms through the C ABI. Peak process RSS includes the model, the independent reference matrix, Swift, Rust and mapped pages. The larger run took place while other development jobs were active. Encoding dominates initial indexing cost. These figures describe reproduction of a numerical nearest-neighbor ranking. The separate labeled relevance experiment measures usefulness to a reader.

### A million sentence embeddings

The separate [disk-backed study](../MemoryEngine/benchmarks/LargeCorpus.swift) used one million synthetic sentences. Each sentence includes a project setting to keep all the combinations distinct. The indexed text is templated English. Every row has an actual 512-dimensional English Apple sentence embedding. These figures measure nearest-neighbor agreement. Relevance for real work and Korean queries needs a separate test.

Two processes encoded toward each other. The [first](../MemoryEngine/benchmarks/encode-1000000.json) produced 595,968 vectors in 9,717.53 s. The [second](../MemoryEngine/benchmarks/backfill-1000000.json) produced 404,032 in 7,594.42 s. Their times overlap. Both checked SHA-256 digests on completed blocks before reusing them. The reference occupies roughly 2 GB separately from the compact index.

| Measure | [First build and search](../MemoryEngine/benchmarks/large-1000000.json) |
| --- | ---: |
| Results shared with the exact top ten | 593/640 (92.66%) |
| Exact winner ranked first | 59/64 |
| Stored vector retrieved itself first | 64/64 |
| Returned cosines checked within 0.00001 | 640/640 |
| Median and 95th percentile with Swift bridge | 29.58 ms and 5,575.63 ms |
| Apply and compact | 370.13 s and 26.81 s |
| Index | 2,337,353,048 bytes |
| Peak process RSS | 2,945.77 MiB |

Accelerate scored all 64 queries together against the stored vectors in 8.54 s. That is a batched exact reference. The Rust searches ran separately and were interleaved with the self checks. Query timing excludes sentence encoding. A single sweep on this busy Mac had long pauses. [Three repeat passes](MemorySweep.md) preserve all slow samples and report process-level counters. The measured engine predates later projection and route features. Separate [workspace measurements](MemoryEvaluation.md) cover the cost of building and revising a mixed catalog with no vectors.

To reproduce on a Mac with the English model, run `MemoryEngine/scripts/benchmark.sh large 1000000`. This also generates any missing blocks. Use `encode` and `backfill` instead of `large` in two terminals to prepare blocks in parallel. Then run `large` for the independent reference and Rust searches. Expect hours of preparation and several gigabytes of scratch space. A quick check can use `large 1041`.

### Five representations per relationship

[Fields.swift](../MemoryEngine/benchmarks/Fields.swift) creates 1,024 relationships and 5,120 genuine Apple sentence vectors. Each group covers the original work description, a role, a relationship, project context and an event. There are 64 query-to-record probes and 64 record-to-record neighbor lookups. For each returned ID the reference checks all five fields or all 25 possible pairs. It separately verifies that forgetting a relationship decreases the live vector count by five and excludes the ID as both origin and neighbor before and after compaction.

The [initial implementation](../MemoryEngine/benchmarks/fields-first.json) could discover a candidate through one field while missing a stronger field in a different cell. It reported the best available cosine for 622 of 640 query results and 638 of 640 neighbors. With the [shortlist verification pass](../MemoryEngine/benchmarks/fields.json), all 1,280 returned scores matched the independently calculated maximum to within 0.00001. Query top-ten overlap increased from 96.09% to 99.06%. Neighbor overlap was 99.22%. An exact cosine for each returned ID still leaves room for missed candidates. The single-field timings above preceded this refinement.

## Extending this projection

- A new provider should assign canonical opaque identifiers, keep an evidence and revision lookup for every result, and emit complete upserts or explicit removals. Preserve independence between different sources supporting a shared claim.
- Use provider-computed vectors only within their declared model space. An additional vector representation consumes a field slot and approximately four bytes per dimension plus index overhead. Test it against actual query labels and exact cosine before changing the field policy.
- Add a new scoring prior in the caller when it needs permissions, time or evidence semantics. Keep component scores and hop counts inspectable. A factual assertion or a quote must be checked against the current source even when a semantic score is high.
- Extend an operation only with a coordinated schema change in both clients and the Rust decoder. Add a C-boundary test, a deterministic tie case, a negative privacy case and a recovery case where applicable. Use a new ABI version for incompatible wire changes and a new directory plus format identifier for incompatible disk layouts.

### Identifier search and term upgrades

Term version 2 adds a whole posting for an ASCII label of up to 320 bytes that contains letters and digits with internal hyphens or underscores. The analyzer folds case and width, so a full-width label and a Korean particle attached to the end still match. It also keeps component words for ordinary prose. A standalone code looks up the complete posting. Swift verifies the spelling against the current readable fact after retrieval, including vector and neighborhood candidates. See [the crowded-label study](MemoryValidation.md).

The [analyzer tag](../MemoryEngine/src/lexical.rs) in a nonempty frame identifies reusable postings independently of the Swift catalog. Change that tag together with `MemoryCatalog.lexicalVersion` when document analysis changes. When a compatible checkpoint lacks the current term version, the first synchronization repacks its live facts and records the new generation and term version. It retains the original source records, embeddings and receipt history. A changed access policy or an inconsistent generation still requires the normal rebuild. An interrupted repack is subject to the same generation check.

### Source totals and forgotten evidence

A small table in the derived SQLite catalog holds eligible source counts and excerpt bytes by project, including a bucket for unassigned records. The budget calculation sums these totals. Initial indexing groups the catalog once. A later edit subtracts the earlier project contribution and adds the current one inside the transaction that replaces the source. This covers moving a task between projects and moving its linked notes.

A forgotten relationship stops contributing to the source count and baseline. Two observations at the same location count their shared passage once until both are forgotten. A source with no remaining observations keeps a key for change detection and no title, revision, project or excerpt bytes. This leaves the authored record available to its original module. Excluding the source is the control for removing every claim and passage that relies on it.

Earlier catalogs get a one-time recount. If the workspace has a forget decision and the checkpoint predates these totals, Daymark reprojects authorized records and clears derived receipts and vectors. This avoids carrying earlier counts into a new baseline. The [tests](../Tests/DaymarkCoreTests/MemorySourceTotalsTests.swift) cover migration, dependent notes, unfiling, rollback and partial removal.
