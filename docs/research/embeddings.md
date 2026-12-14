# Daymark embedding providers and evaluation

Tested on 14 December 2026 on an Apple M1 Pro with 16 GiB RAM, macOS 26.6.2, Swift 6.3.2 and Python 3.14.6. The [setup guide](../Embeddings.md) covers local installation and provider settings. No model weights, Python wheels, native model-server executable or API key ship with this code.

## Decision

Keep the default offline with an installed Apple model. For English and Korean in a single index, offer **Qwen3 via llama.cpp** and **Multilingual E5 example** as explicit choices. On this Mac, Qwen3 retrieved more of our expected passages first in every language direction. E5 offered lower latency and smaller vectors. The two Apple language models use different vector spaces. Even a perfect dimensional match cannot make those spaces interchangeable.

The benchmark below measures embedding retrieval independently of graph expansion, authorization filtering, evidence validation, reranking and persistence. A correct nearest neighbor alone never establishes a fact.

## How it works

The [Swift implementation](../../Sources/DaymarkCore/Embeddings) exposes `MemoryEmbeddingSettings`, `MemoryEmbedder` and separate query and passage uses.

1. The caller checks source rights and exclusions **before** constructing any input. It owns the decision to contact a provider and checks authorization again when displaying a result. The embedder has no database handle and cannot discover new records. A switched-off model declines requests.
2. A request contains at most 32 nonblank inputs. Each passage fits 2,048 UTF-8 bytes, each query 4,096 before prefixes. The language guard is deterministic. It checks scripts, so it cannot distinguish all languages that share a writing system. Batch errors identify the offending index without disclosing text.
3. Apple inference uses a single actor with at most one loaded model. It checks installed assets, pins the identifier and revision, and never calls the asset downloader. Mean pooling combines all returned subword vectors. The framework truncates to its token limit, 256 for both tested assets. See [Apple’s multilingual model session](https://developer.apple.com/videos/play/wwdc2023/10042/) and [token-level results](https://developer.apple.com/documentation/naturallanguage/nlcontextualembeddingresult).
4. A server request uses [the compatible embeddings format](https://developers.openai.com/api/reference/resources/embeddings/methods/create) with an exact model ID, an input array and float encoding. E5 needs query and passage prefixes in both languages. The local E5 worker truncates to 512 tokens, pads per group of at most eight, averages hidden states with the attention mask and applies L2 normalization. The recipe follows the [E5 model card](https://huggingface.co/intfloat/multilingual-e5-small) and [technical report](https://arxiv.org/abs/2402.05672). Qwen3 uses an English retrieval instruction on queries, unmodified passages and last-token pooling in the server, following the [publisher’s recommendation](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF).
5. Responses require a matching model ID, complete, unique row indices and the declared width. Rows are reordered by index. The client rejects empty, zero, nonfinite or mismatched outputs. Double-precision accumulation avoids overflowing the norm of a finite float vector. Every returned vector is L2-normalized, so a dot product yields cosine similarity. No result is fabricated when a model is absent.
6. The cache namespace includes the pipeline version and normalization. For Apple it includes language, model identifier, revision, width, token limit and pooling. For a service it covers the endpoint, model, explicit revision, width, template, pooling and credential scope. SHA-256 makes the configuration identifier compact. It has no role in generating semantic coordinates. Include **query versus passage** in a cache key because the same string may take different prefixes. A server can change weights behind an alias, so the operator must update the declared revision. Changing preprocessing code requires a pipeline-version change.

The model receives only the selected input, but that text may contain sensitive facts. Treat embeddings and derived search hits as private data. Keep source authorization, model authorization and access to cached vectors separate. A previously embedded record still needs permission at retrieval time.

### Network boundary

- A loopback service still counts as network access. HTTP is restricted to the literals `127.0.0.1`, `[::1]` and `localhost`. The client maps `localhost` to the IPv4 literal and disables proxies for local requests. Remote endpoints require HTTPS. URL credentials, query strings, fragments and redirects are rejected.
- An optional bearer token comes from a saved Agents Keychain item. Settings keep a reference bound to profile ID, provider and endpoint. Use `validate(profiles:)` with currently enabled profiles before saving or using a service. Changing the endpoint cannot borrow the old credential.
- The client uses ephemeral sessions without cookies, URL cache or saved HTTP credentials. It caps decoded response bodies at 4 MiB, limits request inactivity to 30 seconds and total resource time to 90 seconds, and checks cancellation before returning a batch. Error descriptions exclude provider bodies. Local servers can still retain text or communicate with other services.
- The [editor](../../Sources/Daymark/Modules/MemoryEmbeddingsEditor.swift) checks Apple availability without a test request. A separate confirmation reviews the endpoint, model and two synthetic queries before testing a server. An indexed response verifies the transport contract. It cannot verify that a provider actually used the declared weights.

## Runtime options considered

| Runtime | Practical assessment | Evidence |
| --- | --- | --- |
| Apple Natural Language | Installed contextual assets are a dependency-free starting point. Pooling contextual token vectors is an application choice. Apple also offers sentence embeddings for some languages. On this Mac, a standalone English sentence embedding was available, Korean was unavailable. | [NLContextualEmbedding](https://developer.apple.com/documentation/naturallanguage/nlcontextualembedding), [NLEmbedding](https://developer.apple.com/documentation/naturallanguage/nlembedding) |
| llama.cpp | A GGUF embedding model can run on Metal and expose pooled vectors through the compatible API. A dedicated embedding model, explicit alias, context budget and correct pooling matter. Tested Qwen3 with all 29 layers offloaded on this Mac. | [Server flags and response formats](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md), [Metal build](https://github.com/ggml-org/llama.cpp/blob/master/docs/build.md) |
| ONNX Runtime | An official graph and tokenizer avoid model-conversion drift. The CPU worker uses two intra-op threads and one inter-op thread, with spinning disabled. It adds setup and process memory, and preserves one shared space across languages. | [Thread controls](https://onnxruntime.ai/docs/performance/tune-performance/threading.html), [pinned E5 files](https://huggingface.co/intfloat/multilingual-e5-small/tree/614241f622f53c4eeff9890bdc4f31cfecc418b3/onnx) |
| Core ML | Model conversion and flexible shapes require parity checks for tokenization, padding, attention masks and pooling. Our experimental ONNX Core ML provider split this graph into 38 partitions, accepted 562 of 623 nodes and emitted dynamic-shape diagnostics. It finished with CPU fallback available and much higher latency. A native conversion with bounded sequence buckets remains untested. | [Core ML conversion guide](https://apple.github.io/coremltools/docs-guides/source/convert-learning-models.html), [ONNX Core ML execution provider](https://onnxruntime.ai/docs/execution-providers/CoreML-ExecutionProvider.html) |
| MLX and oMLX | Apple silicon users can configure a compatible [oMLX embedding server](https://github.com/jundot/omlx) and select its model’s actual rules. Direct MLX integration would add another inference runtime, tokenizer and model packaging path. No live oMLX installation or MLX speed claim was tested here. | [MLX](https://github.com/ml-explore/mlx), [oMLX implementation](https://github.com/jundot/omlx/blob/main/omlx/server.py) |
| Rust inference | Candle supports native tensor operations and Metal kernels. A dedicated encoder still needs exact weight mapping, preprocessing and numerical comparison. Rust bindings for ONNX Runtime provide a different option with a native runtime dependency. The indexing engine can accept validated float vectors independently of the provider. | [Candle](https://github.com/huggingface/candle), [ort](https://github.com/pykeio/ort), [FastEmbed](https://github.com/Anush008/fastembed-rs) |

### Software notices and provenance

The Daymark client uses Apple system frameworks. The [optional local Qwen3 package](local-qwen.md) adds a signed helper and llama.cpp libraries. Weight files, Python and model servers remain external. The table records tested inputs and license sources for anyone reviewing distribution. A different checkpoint, quantization or server build needs its own review.

| Component | Version or revision | License and notice location |
| --- | --- | --- |
| Apple models and system frameworks | English and Korean revision 1, 512 dimensions each | System assets provided by macOS. No Apple weights were extracted or bundled. |
| Qwen3 Embedding 0.6B | [Official Q8_0 GGUF](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/tree/370f27d7550e0def9b39c1f16d3fbaa13aa67728), 1,024 dimensions | Model card declares [Apache 2.0](https://www.apache.org/licenses/LICENSE-2.0). |
| llama.cpp | [b13265](https://github.com/ggml-org/llama.cpp/releases/tag/b13265), upstream macOS arm64 archive | [MIT](https://github.com/ggml-org/llama.cpp/blob/d6d4bb970bfc78caa05259f73641d686e9ab1afc/LICENSE), copyright 2023–2026 The ggml authors. The archive includes its own LICENSE. |
| Multilingual E5 small | [Official ONNX checkpoint](https://huggingface.co/intfloat/multilingual-e5-small/tree/614241f622f53c4eeff9890bdc4f31cfecc418b3/onnx), 384 dimensions | [Model card](https://huggingface.co/intfloat/multilingual-e5-small) declares [MIT](https://opensource.org/license/mit). |
| Python worker | NumPy 2.5.5, Tokenizers 0.23.3, ONNX Runtime 1.32.0 | [NumPy BSD and bundled notices](https://github.com/numpy/numpy/blob/main/LICENSE.txt), [Tokenizers Apache 2.0](https://github.com/huggingface/tokenizers/blob/main/LICENSE), [ONNX Runtime MIT](https://github.com/microsoft/onnxruntime/blob/main/LICENSE) and [third-party notices](https://github.com/microsoft/onnxruntime/blob/main/ThirdPartyNotices.txt). |
| Evaluated alternatives | Separate from the shipped client | [Core ML Tools](https://github.com/apple/coremltools/blob/main/LICENSE.txt) uses BSD-3-Clause, [MLX](https://github.com/ml-explore/mlx) uses MIT, [oMLX](https://github.com/jundot/omlx) uses Apache 2.0. [Candle](https://github.com/huggingface/candle) and [ort](https://github.com/pykeio/ort) provide MIT and Apache 2.0 licenses. |

In the tested environment the ONNX wheel included `onnxruntime/LICENSE` and `onnxruntime/ThirdPartyNotices.txt`. NumPy included notices under its distribution’s `licenses` directory. The Tokenizers wheel identified Apache licensing in its package metadata. Its [upstream license](https://github.com/huggingface/tokenizers/blob/main/LICENSE) is separate. Direct worker dependencies are pinned. Transitive wheel versions may vary with Python and platform. Before redistributing any external artifacts, review all installed dependencies and applicable notices.

| Verified input | SHA-256 |
| --- | --- |
| Qwen3 GGUF | `06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439` |
| llama-b13265-bin-macos-arm64.tar.gz | `aad699da2ec80e62944588d90d88f83eae466481a78e5556c3caffd3f3a56cf7` |
| E5 model.onnx | `ca456c06b3a9505ddfd9131408916dd79290368331e7d76bb621f1cba6bc8665` |
| E5 tokenizer.json | `0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39` |

## Retrieval evaluation

[The development fixture](../../scripts/embeddings/relevance.json) has 32 synthetic situations. Each contains an English and Korean passage and corresponding query. Eight queries are literal phrases and 24 are paraphrases. The [held-out fixture](../../scripts/embeddings/holdout.json) has 24 different situations, all paraphrases. Within each language, held-out questions share no whole word with their intended passage when split on Unicode word characters and lowercased. This intentionally stresses paraphrase retrieval and disadvantages exact search. It says little about the frequency of literal lookups in real workspaces.

Each test uses only the target language’s passages, with one labeled source per query. For example, EN → KO asks an English question against Korean passages. The Swift harness runs the existing `RecallSearch.find` on notes with empty titles, then separately sorts normalized passage vectors by cosine similarity to the query. The model sees the passage body and its declared preprocessing. It receives no query labels, answer IDs or document titles. The same embedded inputs are reused for both language directions.

**First** is the number of correct first results, so dividing by the question count gives both precision and recall at one. **Top 3** is the number recovered in the first three slots. Divide by the question count for recall at three, or three times that count for precision at three. A blank search result scores zero. MRR@10 averages the reciprocal rank of the correct source up to rank ten, with zero beyond it.

### Development set

Each row uses 32 queries. The paraphrase column is a subset of 24.

| Provider | Query → passage | First | Top 3 | Paraphrase first | MRR@10 |
| --- | --- | ---: | ---: | ---: | ---: |
| Recall | EN → EN | 8 | 8 | 0 | 0.250 |
| Recall | EN → KO | 0 | 0 | 0 | 0.000 |
| Recall | KO → EN | 0 | 0 | 0 | 0.000 |
| Recall | KO → KO | 8 | 8 | 0 | 0.250 |
| Apple | EN → EN | 11 | 21 | 6 | 0.564 |
| Apple | KO → KO | 13 | 17 | 5 | 0.508 |
| E5 | EN → EN | 23 | 28 | 15 | 0.816 |
| E5 | EN → KO | 21 | 28 | 16 | 0.771 |
| E5 | KO → EN | 17 | 24 | 11 | 0.651 |
| E5 | KO → KO | 22 | 27 | 14 | 0.779 |
| Qwen3 | EN → EN | 30 | 32 | 22 | 0.958 |
| Qwen3 | EN → KO | 28 | 32 | 21 | 0.927 |
| Qwen3 | KO → EN | 28 | 30 | 20 | 0.911 |
| Qwen3 | KO → KO | 26 | 29 | 18 | 0.863 |

The 16 lexical citations all reopened against the expected source and matched the original citation. Dense results here are source IDs. This harness does not generate answers or assess generated citations. The garden query about leaving the hose in a shed missed first place in all four Qwen3 directions. A real user might instead name the vegetables or the rain, which would change the result.

### Held-out set

Each row uses 24 paraphrases. The fixture was kept separate until the first retrieval tuning pass was frozen. Its SHA-256 is `77c26b8c30362feaac98ea4872e67c792468f0ccf80d7ce21dbb766c2e7b9e49`.

| Provider | Query → passage | First | Top 3 | Precision @1 | Recall @3 | MRR@10 |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Recall | Each direction | 0 | 0 | 0% | 0% | 0.000 |
| Apple | EN → EN | 8 | 15 | 33.3% | 62.5% | 0.500 |
| Apple | KO → KO | 12 | 13 | 50.0% | 54.2% | 0.565 |
| E5 | EN → EN | 20 | 23 | 83.3% | 95.8% | 0.906 |
| E5 | EN → KO | 12 | 18 | 50.0% | 75.0% | 0.656 |
| E5 | KO → EN | 19 | 23 | 79.2% | 95.8% | 0.874 |
| E5 | KO → KO | 12 | 14 | 50.0% | 58.3% | 0.605 |
| Qwen3 | EN → EN | 24 | 24 | 100% | 100% | 1.000 |
| Qwen3 | EN → KO | 19 | 22 | 79.2% | 91.7% | 0.871 |
| Qwen3 | KO → EN | 23 | 24 | 95.8% | 100% | 0.972 |
| Qwen3 | KO → KO | 17 | 23 | 70.8% | 95.8% | 0.821 |

The weaker Korean targets are a reason to show more than one candidate and keep exact search available. The figures are conditional on these small synthetic sets, this preprocessing and one target per question. The translations share situations, so the 96 query-direction pairs are correlated.

### Timing and resource use

Selected development runs are shown in milliseconds. The first-query column includes model load for Apple. The two server processes start separately before their first queries. Batch time covers one call for all 32 passages in a language. Each warm query is a separate call. Server measurements include HTTP, JSON and client validation. They exclude indexing, graph search and rendering.

| Provider | Language | First query | Batch of 32 | Warm p50 | Warm p95 |
| --- | --- | ---: | ---: | ---: | ---: |
| Apple | EN | 1,556.1 | 1,125.9 | 33.3 | 59.4 |
| Apple | KO | 445.1 | 1,257.8 | 21.2 | 30.7 |
| E5 CPU | EN | 46.6 | 494.0 | 13.5 | 19.5 |
| E5 CPU | KO | Shared | 681.5 | 16.1 | 23.8 |
| E5 Core ML experiment | EN | 1,519.5 | 1,564.1 | 392.4 | 679.1 |
| E5 Core ML experiment | KO | Shared | 2,061.3 | 388.1 | 496.5 |
| Qwen3 Metal | EN | 219.2 | 805.6 | 21.9 | 25.6 |
| Qwen3 Metal | KO | Shared | 771.4 | 21.8 | 26.4 |

For comparison, the lexical pass over these 32 notes took median 0.062 ms for English queries against English and 0.107 ms for Korean against Korean. The latency gap makes cached embeddings and a fast lexical path valuable.

| Run | Startup | Peak resident memory | Encoder tokens |
| --- | ---: | ---: | ---: |
| E5 CPU | 2.01 s | 1,256.8 MiB server | 2,707 |
| E5 Core ML experiment | 9.14 s | 1,810.3 MiB server | 2,707 |
| Qwen3 Metal | 9.71 s | 1,191.4 MiB child high-water mark | 3,453 |

E5 startup covers digest verification and loading after imports. For Qwen3 it covers launching the server through readiness, after digest verification. Filesystem and shader caches were left intact. A later Qwen3 run reached readiness in 0.76 s and recorded the prompt total above through [llama.cpp metrics](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md). The CPU and Core ML E5 runs yielded the same measured rankings at these cutoffs. Peak RSS for the Swift process combining Recall, both Apple models and the E5 client was 95.6 MiB. For Qwen3, macOS child resource counters cover the server and Swift process. Resident memory excludes some GPU allocations.

E5 token counts come from summing actual attention masks. Counts include prefixes, special tokens and one first-query warmup before the 64 queries and 64 passages. On the held-out fixture E5 processed 2,306 tokens and llama.cpp reported 2,883. These are encoder inputs. There is no answer-generation charge, context-saving estimate or general-purpose chat token count in this test.

The **10,000-passage run** generated distinct short inputs by alternating English and Korean and adding a serial number to each passage. It measured end-to-end E5 CPU encoding through the Swift client, with no vector cache. The client discarded validated vectors after each batch. The 313 sequential requests used 313,270 input tokens and took 154.056 s, or 64.911 passages per second. Batch p50 was 465.727 ms and p95 was 704.591 ms. Peak RSS reached 1,483.0 MiB for the server and 17.9 MiB for Swift. CPU time totaled 254.18 s for the server and 4.32 s for Swift. At four bytes per coordinate, retaining 10,000 uncompressed 384-dimensional vectors would take 15,360,000 bytes before index overhead.

These timings were collected on a shared development Mac. They are single-run measurements, sensitive to cache state, background work, text length and batching. The 10,000-input test measures throughput with repeated topics. It does not establish retrieval quality at that scale or memory consumption of a persistent graph.

## Reproduce

Use [the setup guide](../Embeddings.md) to prepare the chosen model. Stop the manually started example server if it is no longer needed. The scripts below build the release DaymarkCore target, use synthetic fixtures and create their own loopback server on an OS-assigned port. They never scan current service profiles. A temporary directory isolates the database environment and server logs. Commands run from the checkout root.

```bash
scripts/embeddings/evaluate.sh
scripts/embeddings/evaluate.sh --holdout
scripts/embeddings/evaluate.sh --throughput
scripts/embeddings/evaluate.sh --coreml
```

The last command requests the experimental Core ML execution provider, which can emit shape diagnostics on this checkpoint. The default E5 worker always uses CPU. To evaluate Qwen3, give the runner a trusted local server executable and the official Q8_0 file. It validates the model digest and launches the server with a temporary home, offline mode, the web interface disabled and a local port assigned to that process.

```bash
model=.build/qwen/Qwen3-Embedding-0.6B-Q8_0.gguf
scripts/embeddings/evaluate.sh --llama "$(command -v llama-server)" "$model"
scripts/embeddings/evaluate.sh --llama "$(command -v llama-server)" "$model" --holdout
```

[Benchmark.swift](../../scripts/embeddings/Benchmark.swift) contains the ranking and timing code. [The E5 server](../../scripts/embeddings/serve-e5.py) and [llama.cpp runner](../../scripts/embeddings/evaluate-llama.py) report usage counters. [The core tests](../../Tests/DaymarkCoreTests/MemoryEmbeddingTests.swift) exercise offline assets, input boundaries, cancellation, credential scope, payloads, model namespaces, response ordering, normalization and corrupt responses. They need no external provider or Keychain item.
