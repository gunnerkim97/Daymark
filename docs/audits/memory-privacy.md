# Memory authorization audit

15 December 2026, Seoul. I used the core and CLI at `339dda0832b8cb11245baa19a82b85f513933629` in a separate build directory. Every workspace, source, permission and agent response in the checks was synthetic. The checks used SQLite, the native Rust index and local CLI/MCP processes. I did not open the desktop app or connect to a model server.

## What I reproduced

The [regression cases](../../Tests/DaymarkCoreTests/MemoryPrivacyTests.swift) exercise the public service from both the desktop and worker sides. Each starts with a new database.

| Action | Observed before the fix | Expected result now |
| --- | --- | --- |
| Merge an ordinary note's “Morning” into “Canarycorn” from an approved diary entry. Edit or exclude the diary. | “Canarycorn uses Clay” still appeared in tools and the relationship export. | “Morning” returns. The old name disappears from graph traversal, the export, proposed embedding inputs and the rule label. An inactive rule can still be removed. |
| Correct the object of a claim whose subject came from private writing, then revoke that writing. | The correction exposed a subject copied automatically from the revoked source. | The new personal statement retains a reference to the source of its subject. It stays out of Memory while that name is unavailable. |
| Exclude a project that owns a task and a linked Library note. | The note became globally visible as an unassigned record. | An assigned record requires its real parent. The same check covers research, focus, routines, agent runs, files and entries. Unassigned records remain usable. |
| Grant access to a reply while its parent remains private. Make an attached note private, or move it to another project. | Approving the final reply alone exposed output that could repeat earlier material. | Each parent and comparison input needs its own current grant. Explicitly attached notes must be authorized in the same project. |
| Synthesize a research answer with highlights. Mark the source private, then exclude the question. | The generated bibliography disclosed a private source title. The answer title retained the excluded question. | A matching current question and verified bibliography expose the written answer only. Generated highlights and references stay out. An unavailable owner suppresses the answer. |
| Put a credential-shaped fixture after a newline, inside quoted JSON or after a tab. | Escaping the text for SQLite JSON storage masked patterns from the existing filter. | Escaped records are checked again as decoded strings. Plain multiline English and Korean text passes. |
| Rename a task linked from a note, then replay a retrieval made before the rename. | The old receipt showed a name introduced later. | A linked label changes the relationship revision. Old evidence requests fail and replay omits the changed relationship. |
| Save two proposals using the same source passage, then remove one. | A single observation key let one entry overwrite the other's source association. | Each entry has its own occurrence. One passage counts once, and deleting one proposal leaves the other available. |
| Forget a relationship, then merge its subject. Also try forgetting just one separated name and rebuilding. | A name change could restore the hidden relationship. A first fix also hid a separate source sharing the original name. | A forget decision records the original relationship and source pairs that supported it. Rebuilding and undoing the merge preserve unrelated occurrences. |
| Replace a relationship that ended two minutes ago. | Replacement stretched the earlier interval up to the present. | The stored historical end remains the earlier of its own end and the replacement time. |

## Boundaries and implementation

[MemorySources](../../Sources/DaymarkCore/Memory/MemorySources.swift) records each underlying record it follows. A missing task, excluded project or disabled provider never creates an unassigned fallback. Earlier research revisions without a current matching bibliography and edited task digests cannot establish the authority for their copied material. A reading digest needs an intact digest, run and routine. A conversation with a research attachment containing a hidden appendix is withheld as a whole.

[MemoryCatalog](../../Sources/DaymarkCore/Memory/MemoryCatalog.swift) keeps original endpoints relevant to saved name rules in the disposable `aliasInputs` table. [MemoryRules](../../Sources/DaymarkCore/Memory/MemoryObservations.swift) resolves a merge from a live occurrence in that project. A rule cannot supply its own evidence. A second pass inside the same catalog transaction follows changed rules back to their inputs before writing final graph edges. Editing a saved alias rule still triggers a full rebuild. Editing a source can update just the affected inputs.

New merges store the canonical ID and kind without duplicating the selected spelling. Old stored spellings grant no access. The desktop should obtain labels through `MemoryService.aliases(project:)`, including when asking to remove a rule. Automatic briefings stop when Agents is disabled and cannot submit proposals. Explicit synchronization returns workspace-wide maintenance figures and is desktop-only. Automatically refreshed tool reads retain project-scoped counts.

## Verification

- `scripts/check-core.sh` passed 606 methods in the isolated package using the Command Line Tools assertion runner. The total includes 19 privacy regressions. The focused privacy suite also ran with `TZ=America/New_York`.
- `swift build --product daymarkctl -j 2` and [the Memory CLI tests](../../Tests/CLI/memory.py) passed. I also kept a client open on each MCP revision while editing its approved diary fixture from another connection. Entity lookup, search, expansion, timeline and receipt replay omitted the revoked name. A fresh CLI process resolved the original name.
- Restoring a backup beside an older catalog with matching policy, row counts, sequences and record IDs forced a rebuild. The older entity was absent from expansion and export.
- The cross-project ranking check used two paths sharing one endpoint. Adding an outside edge left the permitted search scores and token baseline unchanged. Project-restricted callers could neither traverse that edge nor open its receipt.

## Scale check

I inserted 100,000 distinct personal statements in one transaction. Two names participated in one merge. Embeddings were off. With debug Swift and the release Rust library, the final run on a shared Mac took 75.042 seconds to index the 100,000 edges. Two original endpoint rows supported the rule. An unchanged pass took 15 ms. Adding an unrelated statement touched one source in 63 ms. Deleting the target touched two sources and three relationship IDs in 694 ms including compaction. The next lookup resolved the original name and returned no stale target. These are single-run timings for one sparse alias. They do not measure dense merges or a release app.

## Remaining limits

- The catalog format fingerprint changed. The next synchronization regenerates derived files and discards prior retrieval receipts and embedding caches. Direct, unaliased evidence keeps its earlier review key. Claims relying on linked names or cited proposals can require review again.
- Old corrections and forget decisions may lack provenance. Only newly written corrections and decisions reliably identify copied subjects and all original source pairs. A suppressed correction remains in the workspace and its backups. The ordinary indexed-sources list omits unavailable entries.
- Credential recognition is a heuristic. The app cannot identify every manually copied passage or remove exports, already sent prompts or earlier backups. The catalog and Rust files hold readable local data. No physical erase guarantee was tested.
- These checks cover the core and CLI in the isolated package. Native permission sheets, interrupted writes during machine shutdown, external model behavior and app packaging were outside this audit. Receipt checks for trust-only changes are handled separately in the agent-session work.
