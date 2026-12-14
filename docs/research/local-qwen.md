# Bilingual search without a server

Daymark can run [Qwen3 Embedding 0.6B Q8_0](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/tree/370f27d7550e0def9b39c1f16d3fbaa13aa67728) in a private helper process. The main executable, command-line tools and Rust graph library stay universal. The optional worker and its inference libraries target arm64. See [installation and removal](../Embeddings.md#use-qwen3-on-this-mac).

## Build the worker

From the package root on a Mac with the Swift and Rust toolchains set up, run `DAYMARK_QWEN=1 scripts/package.sh`. Plain `scripts/package.sh` omits this helper. The [build script](../../scripts/embeddings/native/build-helper.sh) verifies the SHA-256 of the [llama.cpp b13265 archive](https://github.com/ggml-org/llama.cpp/releases/tag/b13265), headers and notices. It compiles the [worker](../../scripts/embeddings/native/DaymarkVector.cpp) against the exact [C interface](https://github.com/ggml-org/llama.cpp/blob/d6d4bb970bfc78caa05259f73641d686e9ab1afc/include/llama.h). It copies only the required dylibs, signs nested code, and installs the upstream [MIT license](https://github.com/ggml-org/llama.cpp/blob/d6d4bb970bfc78caa05259f73641d686e9ab1afc/LICENSE) and notices in Contents/Resources. One linked ggml library provides RPC support in the upstream build. The helper registers no remote devices, starts no server and performs no plugin discovery.

The cache is `.build/daymark-llama/b13265`. With these verified inputs already available, `DAYMARK_OFFLINE=1` makes the helper build fail on any unavailable input. Swift and Rust dependencies must also be present for a full offline build. Model weights remain separate. The model card identifies the [Apache 2.0 license](https://www.apache.org/licenses/LICENSE-2.0).

## Authorization and limits

- The app and CLI locate the worker relative to their own executable. Neither a workspace nor a client can set the worker path, model path or download endpoint. A separately approved installation uses an ephemeral session without cookies, URL credentials or caching. The pinned HTTPS request can redirect to Hugging Face file hosts. Installation requires an exact hash and publishes without overwriting a file.
- The helper rechecks the digest on its opened file before accepting text. It receives batches of at most 32 inputs over stdin and sends binary little-endian vectors over stdout. The text is never a command argument. A minimal child environment excludes provider keys. A timeout or cancellation ends the process. Stdin closure also ends it.
- The model uses last-token pooling, a query-only instruction, literal input instead of parsing special tokens, and 1,024-dimensional vectors normalized in Swift. Cache identities include the weight hash, helper revision and preprocessing version. Changing between the local and server providers invalidates prior vectors even when the model names look similar.
- Each process serializes requests. The desktop releases its idle helper after 45 seconds and daymarkctl after 8. Empty lock files in the model directory coordinate processes. Each 8 GiB of physical memory contributes one slot, with a minimum of two and maximum of six. This is a guard against many clients loading large models at once. It cannot predict system pressure. A busy client can return a lexical briefing and report the fallback. Check Memory after an interrupted indexing pass.
- The helper starts with 1,024 tokens of context and grows to 4,608 when needed. A batch can span several evaluations with independent sequence IDs. The Rust index stores vectors and citations persist with the normal authorized catalog. The worker never receives a workspace path. A process keeps the loaded weights until expiry, removal, cancellation, exit or a detected file change.

## Reproduce

~~~sh
DAYMARK_OFFLINE=1 scripts/memory/study.sh local /absolute/path/to/Qwen3-Embedding-0.6B-Q8_0.gguf
~~~

Remove the offline flag to fetch missing build dependencies. This synthetic test creates an isolated app layout and home under a temporary study directory. It refuses to install the model if the home override did not take effect. It exercises the desktop Memory service through the Swift library, including storage, indexing, retrieval and receipt replay. It runs without Apple Calendar, an agent account or a loopback server.

### Observations on an M1 Pro with 16 GiB

The first debug run on the [96 bilingual questions](../../scripts/embeddings/holdout.json) used the earlier ranker from `55cb6ab`. All 96 searches used a vector. The target ranked first in 83 and in the first three in 94. All 288 citations matched the returned source passages. The aggregate estimate was 35,419 tokens against 87,984 for the test's eligible full source set. These numbers measure context, not a hosted model bill. The first English indexing pass took 68.4 seconds including model startup under load. The Korean pass with the same loaded helper took 1.2 seconds. These observations preceded the smaller initial context and the [subsequent filtering changes](../MemoryValidation.md).

A separate short-input Swift test reached about 831 MiB maximum resident memory after reducing the starting context. Two simultaneous processes on one query returned the same normalized vector, with peak resident sizes around 788 and 805 MiB. Shared mapped pages can count in more than one process. Large inputs required more memory. A 4,096-byte input, 32-input batch, cancellation, restart, verified local import and removal were tested independently. Measurements are synthetic, with variable system load. No quality guarantee follows for a different language or corpus.

### Release build with the narrower ranking filter

At `566aff5` the private Apple silicon helper used Metal on the same M1 Pro for all 96 paraphrase questions. The intended note placed first 83 times and in the first three 94 times. The 170 returned quotes all matched their named source passages. The filter returned fewer marginal hits than the previous 288 and kept the same top-three count on this particular set. Selected context was an estimated 22,313 tokens against 87,984 for the complete eligible excerpts. A smaller answer can omit useful secondary sources. These fixtures check a single designated target per question.

| Question → passage | Target first | Target in top three | Returned citations |
| --- | ---: | ---: | ---: |
| English → English | 24 / 24 | 24 / 24 | 35 |
| Korean → English | 23 / 24 | 24 / 24 | 34 |
| English → Korean | 20 / 24 | 22 / 24 | 39 |
| Korean → Korean | 16 / 24 | 24 / 24 | 62 |

Median retrieval took 40.70 ms and p95 took 78.32 ms. The first 81 English model inputs took 13.02 seconds including initialization under concurrent build load. The next 72 Korean inputs took 1.05 seconds. The measurement used a temporary app layout and a verified local model file. It did not test downloading the weights through the installed application.
