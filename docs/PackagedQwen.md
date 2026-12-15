# Verify the packaged Qwen3 helper

Run this on an Apple silicon Mac with Python 3, `sandbox-exec`, a trusted copy of Daymark built with `DAYMARK_QWEN=1`, and the [official local Q8_0 file](Embeddings.md#use-qwen3-on-this-mac). Supply the existing weight file. The test makes no download.

```sh
python3 -B scripts/embeddings/check-package.py dist/Daymark.app /absolute/path/to/Qwen3-Embedding-0.6B-Q8_0.gguf
```

The [runner](../scripts/embeddings/check-package.py) checks the helper signature and model size and SHA-256. It runs the packaged helper directly with networking denied and file writes confined to a disposable folder. It never opens the desktop app, an existing Daymark database or a model account.

The smoke test sends four passages and four questions over the same binary pipe, then reverses the passage order in a third batch. It checks the `DMV1` handshake, exact frame lengths and all 12 vectors. Each vector must contain 1,024 finite floats and have a nonzero norm. It normalizes in Python and compares cosine scores.

On an M1 Pro, the packaged helper from `95bb83c` returned the designated passage first for both Korean questions about English notes and both English questions about Korean notes. The smallest cosine gap over the next passage was 0.1447. All four repeated inputs scored at least 0.999 against their earlier result.

These four deliberately distinct topics check wiring and order. For broader retrieval results see the [96-question bilingual study](research/local-qwen.md). This test does not measure generated answers, model download, account usage or Intel performance.

## Include the desktop index and packaged client

If you already have a matching native build of DaymarkCore, append `--core .build/arm64-apple-macosx/debug` or the corresponding release directory. Use object files from the same source revision as the app. This mode also requires the Swift compiler and enough space for a temporary model copy and compiler cache.

1. Compile the [small fixture](../scripts/embeddings/PackageFixture.swift) against the existing Swift objects. Give it copies of the packaged framework and helper binaries.
2. Verify the temporary home and new database paths before indexing the four synthetic notes through the desktop Memory API.
3. Check the Mac search panel’s read-only Meaning method with the same four questions. Require the intended note first, an unchanged workspace version and no search receipts.
4. Start the packaged `daymarkctl` MCP server with two read-only tools. Ask the same four questions. Verify the selected embedding model and resolve each first claim against the original note ID, quote and claim revision.
5. Move only the temporary weight copy while the client is still open. Require an explicit text fallback on the next query.

Both the checkpoint at `95bb83c` and the local 1.0.0 image with app sources at `dcf338f` used Qwen3 for all four queries. Each top result had the expected note ID and a matching passage. Moving the temporary copy caused the same client to report text fallback on its next query.

The earlier `dcf338f` image had SHA-256 `75a1fc13ee3a5351b4e72efe662f9389d882ed342bc42ac545020b64708a8cd9`. The smallest cosine gap was again 0.1447. Reversing the order gave the same vectors to six decimal places by cosine. The weight file was supplied separately. The test checks the existing parent of its temporary database before creation so the two macOS spellings of `/private/var` and `/var` resolve consistently.

This mode exercises MCP 2025-11-25 over standard input and output. It starts no local HTTP service. The runner removes its temporary model copy, index and test environment on exit. Allow several minutes when builds are running or memory is tight. The older checkpoint took almost six minutes for the complete run including image mounting and cleanup under concurrent build load.

The [December 15 sync build](AccountHandoff.md#open-a-clean-installation) passed the same test. All four queries returned the expected source and matching citation first. The minimum cosine gap was 0.1447. Hiding the temporary model file switched the same client to text retrieval. This checks retrieval. See [the answer study](MemoryAnswerEvaluation.md) for separate results on drafting and review.

## Check the native search window

Use a Mac login session, an existing trusted package and matching debug sources. The [window test](../scripts/embeddings/check-live-search.py) uses the same local model and helper in a temporary home with four notes, four tasks and a project. It opens hidden native controls. Four PNGs remain under `.audit/meaning-native` after success.

```sh
scripts/memory-library.sh
swift build --product Daymark
SKIP_BUILD=1 scripts/check-quick-search.sh
python3 -B scripts/embeddings/check-live-search.py dist/Daymark.app /absolute/path/to/Qwen3-Embedding-0.6B-Q8_0.gguf
```

The regular test checks links and model setup with embeddings off. The second test toggles **Meaning**, inserts two successive chunks of query text in the field, opens **Actions**, returns to the results and presses Return. It checks that an English question about luggage opens the Korean note and a Korean question about meteor watching opens the English one. With the Task filter, an English request for equipment to photograph distant birds opened the Korean task about renting a telephoto lens. A Korean request about passport renewal opened **Visit the district office** through its English notes. All four cases opened the intended records on the development Mac. Lower-ranked suggestions included unrelated passages. None of the queries created a Memory receipt.
