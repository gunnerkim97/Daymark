#!/bin/bash
# Add an arm64-only offline embedding worker to an otherwise universal build.
# Explicit opt-in only. No model or user data is transferred by this script.
set -euo pipefail
base="$(cd "$(dirname "$0")"; pwd)"
root="$(cd "$base/../../.."; pwd)"
target="$1"
[[ -n "$target" && "$target" == /* && "$target" != "/" ]] || exit 2
version=b13265
commit=d6d4bb970bfc78caa05259f73641d686e9ab1afc
repo=https://github.com/ggml-org/llama.cpp
raw=https://raw.githubusercontent.com/ggml-org/llama.cpp/$commit
cache="$root/.build/daymark-llama/$version"
mkdir -p "$cache"/{include,notice}
stage="$(mktemp -d "$cache/build.XXXXXX")"
cleanup_helper() { if [[ -d "$stage" && ! -L "$stage" ]]; then rm -r -- "$stage"; fi; }
trap cleanup_helper EXIT
fetch() {
    local dest="$1" url="$2" hash="$3"
    if [[ -f "$dest" && ! -L "$dest" ]] && printf '%s  %s\n' "$hash" "$dest" | shasum -a 256 -c - >/dev/null 2>&1; then
        return
    fi
    if [[ "${DAYMARK_OFFLINE:-0}" == 1 ]]; then echo "Missing verified input $dest" >&2; exit 1; fi
    curl -qfsSL --retry 2 --proto '=https' --proto-redir '=https' "$url" --output "$stage/file"
    printf '%s  %s\n' "$hash" "$stage/file" | shasum -a 256 -c -
    mv "$stage/file" "$dest"
}

fetch "$cache/llama.tar.gz" "$repo/releases/download/$version/llama-$version-bin-macos-arm64.tar.gz" \
    aad699da2ec80e62944588d90d88f83eae466481a78e5556c3caffd3f3a56cf7
mkdir "$stage/include"
while read -r hash header; do
    prefix=ggml/include
    if [[ "$header" == llama.h ]]; then prefix=include; fi
    fetch "$cache/include/$header" "$raw/$prefix/$header" "$hash"
    cp "$cache/include/$header" "$stage/include/$header"
done < "$base/headers.sha256"
(cd "$stage/include"; shasum -a 256 -c "$base/headers.sha256")

mkdir -p "$target"/{Frameworks,Helpers,Resources}
tar -xzf "$cache/llama.tar.gz" -C "$stage"
lib="$stage/llama-$version"
cp "$lib/LICENSE" "$target/Resources/llama.cpp-LICENSE.txt"
while read -r hash notice; do
    fetch "$cache/notice/$notice" "$raw/licenses/$notice" "$hash"
    cp "$cache/notice/$notice" "$target/Resources/llama.cpp-$notice.txt"
done < "$base/notices.sha256"

# Install exactly the libraries in libllama's link closure. Do not call
# ggml_backend_load_all or execute any upstream CLI, server or installer.
sign=(--force --sign "${DAYMARK_SIGN_IDENTITY:--}")
if [[ "${DAYMARK_SIGN_IDENTITY:--}" != "-" ]]; then sign+=(--options runtime --timestamp); fi
for item in llama ggml ggml-base ggml-cpu ggml-metal ggml-blas ggml-rpc; do
    name="lib$item.1.dylib"
    cp -L "$lib/$name" "$target/Frameworks/$name"
    codesign "${sign[@]}" "$target/Frameworks/$name"
done
worker="$target/Helpers/DaymarkVector"
xcrun clang++ -std=c++17 -arch arm64 -mmacosx-version-min=14.0 -O2 -Wall -Werror \
    -I"$stage/include" -L"$lib" -lllama -Wl,-rpath,@executable_path/../Frameworks \
    "$base/DaymarkVector.cpp" -o "$worker"
codesign "${sign[@]}" "$worker"
codesign --verify --strict "$worker"
lipo "$worker" -verify_arch arm64
