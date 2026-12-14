#!/bin/bash
# Count workspace evidence or MCP discovery overhead. Never starts a
# generation or embedding server. All required native inputs must be local.
set -euo pipefail
cd "$(dirname "$0")/../.."
driver=token_counts.py
if [[ "${1:-}" == "--compact" ]]; then
    driver=compact_counts.py
    shift
fi
if [[ "$#" -ne 1 || ! -f "$1" || -L "$1" || "$(uname -m)" != arm64 ]]; then
    echo "On Apple silicon, supply the local Qwen3 Embedding 0.6B Q8_0 GGUF path." >&2
    exit 2
fi
export DAYMARK_OFFLINE=1
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build --product daymarkctl -j "${JOBS:-2}"
fi
cli="$(swift build --show-bin-path)/daymarkctl"
stage="$(mktemp -d "$PWD/.build/token-study.XXXXXXXX")"
cleanup_token_study() { if [[ -d "$stage" && ! -L "$stage" ]]; then rm -r -- "$stage"; fi; }
trap cleanup_token_study EXIT
scripts/embeddings/native/build-helper.sh "$stage/Contents"
helper="$stage/Contents/Helpers/CountTokens"
xcrun clang++ -std=c++17 -arch arm64 -O2 -Wall -Werror \
    -I.build/daymark-llama/b13265/include -L"$stage/Contents/Frameworks" -lllama.1 \
    -Wl,-rpath,@executable_path/../Frameworks scripts/memory/CountTokens.cpp -o "$helper"
python3 -B "scripts/memory/$driver" "$cli" "$helper" "$1"
