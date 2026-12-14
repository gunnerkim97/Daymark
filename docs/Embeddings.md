# Choose an embedding model

An embedding lets Daymark retrieve a passage when you remember its meaning but have forgotten the exact words. For example, a Korean search for “배송 포장을 바꾼 이유” can surface an English note about ceramic cups breaking in transit. Use a multilingual model for that search. Check the original passage before treating any match as evidence.

## Choose a starting point

| Embedding model | Good fit | What runs |
| --- | --- | --- |
| Apple English | Latin-script material on a Mac with the language asset installed | Apple Natural Language on this Mac |
| Apple Korean | Passages containing Hangul, including text with English names | A separate Apple model on this Mac |
| Qwen3 on this Mac | One English and Korean index, including cross-language questions | A private helper on Apple silicon, launched when needed |
| Qwen3 via llama.cpp | Searching between Korean and English on Apple silicon | A dedicated model server you start |
| Multilingual E5 example | Bilingual search with a smaller vector index | An optional ONNX Runtime server you start |
| Off | Text search alone | No new embeddings |

Apple English is the default. The editor checks for installed Apple assets without downloading anything. The two Apple models use different coordinate systems even when their vector sizes match. Apple English skips Hangul. Apple Korean requires Hangul and permits Latin and Han characters alongside it. Symbol-only titles and incompatible scripts stay available to text search.

For bilingual work, **Qwen3 via llama.cpp** gave the strongest first-place results on our small [English and Korean evaluation](research/embeddings.md). Results varied with the direction of translation. The [offline helper study](research/local-qwen.md) tests the same weights with no server running.

## Use Qwen3 on this Mac

1. On an Apple silicon Mac with the helper build, open **Memory → Settings → Embeddings** and select **Qwen3 on this Mac**. The standard English and Korean Apple options still work independently.
2. Choose **Download** and review the confirmation. The model comes from the [pinned Qwen repository](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/tree/370f27d7550e0def9b39c1f16d3fbaa13aa67728). Its hosts can see your IP address. No Daymark records or credentials are sent. Keep the tab open and allow at least 1.3 GB free for the download and verified copy. Alternatively choose **Choose GGUF** and select the official Q8_0 file. Either route checks the file size and SHA-256 digest.
3. Try **Test offline** to run two example queries. First use can take a minute on a busy Mac. Subsequent requests can reuse the loaded model.
4. Select **Sources** to check what Memory can index. Save the settings. Changing models starts a fresh index. Text search works while embeddings are being prepared.

The model lives under `~/Library/Application Support/Daymark/Models` and is shared by your Daymark workspaces. Installing and removing it take effect even if you cancel the settings sheet. **Remove model** deletes the installed copy. It leaves the original GGUF and the workspace intact. Select **Off** and save in each workspace to clear its cached vectors. Already running clients can finish a request. New requests check the file before use. If verification fails, check the managed file before installing a new copy.

The helper processes text and returns vectors over private pipes. It has no HTTP listener or model account. An Intel Mac, an unpackaged Swift build or a package built without the helper can use the Apple or server choices. If the model is missing or other clients occupy the available memory slots, search can fall back to words and graph links. Check the receipt for the actual method.

## Connect a server

1. Start a dedicated embedding model. Choose **Compatible server** in **Embedding model**.
2. Select a preset or enter the API base URL. Daymark adds `/embeddings`. A local server still receives your text. Keep it bound to loopback. Use HTTPS for any other destination.
3. Enter the exact server model ID, its revision and vector dimensions. Match the input format and pooling method to the model. The server performs pooling. Recording it here helps Daymark recognize when the index needs new vectors.
4. If the server requires a bearer key, choose a saved **Agents** connection under **API key**. Its address is fixed while selected. Choose **None** for a server without a key. Keep credentials out of URLs and all text fields.
5. Choose **Test connection…** to review a request containing just “Lunch plans” and “점심 계획”. Sending it can incur charges. A successful test verifies the model ID, response shape and valid vectors.
6. Review the destination and permitted sources before indexing. A search sends the query. Indexing sends the eligible text being embedded. A service running on your Mac can still log or forward requests. Use an implementation you trust.

If you replace weights, quantization, tokenization, pooling or any other model behavior behind an unchanged ID, **change the revision** before updating the index. A release number or weight checksum works well. The API can echo the requested ID without proving which weights are loaded. Invalidate old vectors when the space changes. Switching off a model stops new embeddings. Use the memory removal controls to erase retained data separately.

## Run Qwen3 locally with llama.cpp

Use a trusted installation of [llama.cpp](https://github.com/ggml-org/llama.cpp/releases/tag/b13265). The example below used the upstream macOS arm64 build b13265 and the official [Qwen3 Embedding 0.6B Q8_0 GGUF](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/tree/370f27d7550e0def9b39c1f16d3fbaa13aa67728). From the project root, this optional command downloads approximately 639 MB from Hugging Face and checks its SHA-256 digest. It sends no Daymark records.

```bash
mkdir -p .build/qwen
model=.build/qwen/Qwen3-Embedding-0.6B-Q8_0.gguf
revision=370f27d7550e0def9b39c1f16d3fbaa13aa67728
curl -q --fail --location --proto '=https' --proto-redir '=https' \
  "https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF/resolve/$revision/Qwen3-Embedding-0.6B-Q8_0.gguf" \
  --output "$model.part" &&
printf '%s  %s\n' 06507c7b42688469c4e7298b0a1e16deff06caf291cf0a5b278c308249c3e439 "$model.part" | shasum -a 256 -c - &&
mv "$model.part" "$model"
```

After verification succeeds, start the server in a terminal and leave it running while you use it. The example binds to this Mac, disables the web interface and restricts browser origins. Other local processes can access the service. Stop it with Control-C.

```bash
llama-server --model .build/qwen/Qwen3-Embedding-0.6B-Q8_0.gguf \
  --host 127.0.0.1 --port 8080 --offline --no-ui \
  --cors-origins localhost --no-cors-credentials \
  --alias qwen3-embedding-0.6b-q8_0 --embedding --pooling last \
  --parallel 1 --batch-size 2048 --ubatch-size 2048 --ctx-size 4096 \
  --threads 2 --threads-batch 2
```

Choose **Presets → Qwen3 via llama.cpp**. The preset uses `http://127.0.0.1:8080/v1`, a 1,024-dimensional output, last-token pooling and a retrieval instruction on queries. Leave passages unprefixed. The command uses the [model publisher’s pooling recommendation](https://huggingface.co/Qwen/Qwen3-Embedding-0.6B-GGUF). Longer queries may require increasing the server’s context and batch limits.

## Run multilingual E5 locally with ONNX Runtime

Use Python 3.12 or newer with compatible binary wheels. The first command below contacts Hugging Face for the official [multilingual E5 small](https://huggingface.co/intfloat/multilingual-e5-small) model and tokenizer, about 487 MB together, then PyPI for Python dependencies. It creates an isolated virtual environment in `.build/e5`. It checks the pinned model files before installing them. It does not require a model account.

```bash
scripts/embeddings/prepare-e5.sh
.build/e5/venv/bin/python -I -B scripts/embeddings/serve-e5.py
```

Choose **Presets → Multilingual E5 example**. The server listens only at `http://127.0.0.1:8765/v1` and uses no API key. It consumes E5 prefixes, averages non-padding token vectors, normalizes a 384-dimensional output and discards requests after use. The worker rejects browser origins and authorization headers. Any local process can still connect. Stop it with Control-C. The worker needs no external service after setup.

To change ports, pass `--port 8766` and update the API base URL. To remove the optional install, stop the server and remove the dedicated `.build/e5` folder. For Qwen3, remove the downloaded GGUF from `.build/qwen`. These directories are separate from your workspace. Clearing SwiftPM build files can remove optional models installed under `.build`.

## Use another compatible service

[llama.cpp](https://github.com/ggml-org/llama.cpp/blob/master/tools/server/README.md) and [oMLX](https://github.com/jundot/omlx) both describe an OpenAI-compatible embedding endpoint. For oMLX, load an embedding model, select **Use oMLX address** and fill in its own ID and configuration. The default address is `http://127.0.0.1:8000/v1`. An address shortcut changes only the destination. Check every other field.

The API must accept an array of strings and return one indexed floating-point vector per input, with the exact model ID. It must supply a pooled output of 1 to 4,096 dimensions. Choose **Plain text** when the provider already prepares input or the model expects no prefixes. For E5, Daymark adds `query: ` or `passage: ` before text in either language. Qwen3 instead adds an English instruction on the query side only.

| Symptom | What to check |
| --- | --- |
| Apple model unavailable | Choose an installed language or a multilingual service. Daymark never initiates a language download. |
| Connection unavailable | Check that the server is running and the base URL ends before `/embeddings`. Use the final address directly. Redirects are refused. |
| Key unavailable | Open Agents and reselect a connection with a key for that exact address. |
| Wrong model or size | Check the alias and actual output dimensions. Some hosts echo an alias even when a different model is loaded. |
| Server rejects a long request | Check token and batch limits. Daymark passes up to 32 inputs, at most 2,048 UTF-8 bytes each for passages and 4,096 for queries, before model prefixes. |
| Good connection but weak matches | Confirm model-specific prefixes, pooling and revision. Compare the original passages in the relevant language and check that sources are eligible. |

See [implementation notes, measurements and software notices](research/embeddings.md) for the exact setup, limits and evaluation commands.
