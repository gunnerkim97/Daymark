# See what Memory is indexing

Open **Memory** while enabling a provider or rebuilding. A longer update shows its current operation, elapsed time and a count where Daymark knows the amount of work. The Memory widget also shows the current operation during a long update.

| Operation | What it means |
| --- | --- |
| Checking sources | Daymark is comparing the workspace with the last successful index and checking permitted source records. A removed or excluded record can count as work. |
| Resolving names and counting sources | The catalog is applying aliases and checking which source material contributes to the project totals. |
| Updating relationships | Each counted identity can add a claim, revise it, leave it unchanged or withdraw it. |
| Building lookups and saving the index | A bulk update can build new search tables and compact the on-disk graph. |
| Verifying | The app checks that the current source selection still agrees with the result. A change can trigger a recheck. |
| Building semantic search | The remaining count measures relationships waiting for their vectors. Several representations can belong to one relationship. |

All projects share this work. During a large update, the numbers show the current step. Counts become final after verification. There is no estimated time to completion. The progress observer sends no source titles, passages or identifiers. It is limited to desktop updates.

## Temporarily pause automatic embeddings

Choose **Pause** in the status card. A batch in progress can finish. The app waits before starting another automatic batch. Daymark still updates text and links, applies exclusions and withdrawals and can search existing embeddings. A search can use a query embedding. You can still explicitly review a server batch.

Choose **Resume** to recheck the workspace and continue from remaining work. This setting lasts until you resume, turn off Memory or reopen the app. It applies to the current desktop instance. It cannot stop a separate client or recall a request already sent.

The Apple model handles at most two passages at a time before releasing its place on the shared model actor, so a search can run between groups. This keeps the indexing batch intact for validation and saving.

Run `scripts/check-memory-indexing.sh` with the English Apple model installed to verify the desktop controls in a temporary workspace. The core progress checks also cover elapsed time, retries and actual record totals without a model.
