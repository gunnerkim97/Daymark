#!/bin/bash
# Offline development-set retrieval only. No answer model, accounts or user
# workspace. "both" needs the verified helper build cache and a local GGUF.
# TSV columns count required excerpts, questions with all/some/no evidence,
# questions with any eligible hit and those with a full passage from their
# own fixture. Shortfalls use the question's original one-based source IDs.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ "$#" == 1 && "$1" == text ]]; then
    model=""
elif [[ "$#" == 2 && "$1" == both && -f "$2" && "$(uname -m)" == arm64 ]]; then
    model="$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")"
else
    echo "Usage: scripts/memory/source-recall.sh text | both /path/to/Qwen3-Embedding-0.6B-Q8_0.gguf" >&2
    exit 2
fi

export CARGO_NET_OFFLINE=true DAYMARK_OFFLINE=1
unset DAYMARK_SIGN_IDENTITY DAYMARK_NOTARY_PROFILE
mkdir -p .build
scratch="$(mktemp -d "$(pwd -P)/.build/source-recall.XXXXXXXX")"
cleanup_recall() {
    if [[ -d "$scratch" && ! -L "$scratch" ]]; then rm -r -- "$scratch"; fi
}
trap cleanup_recall EXIT
contents="$scratch/Study.app/Contents"
mkdir -p "$contents/MacOS" "$scratch/home/Library/Application Support"
if [[ -n "$model" ]]; then scripts/embeddings/native/build-helper.sh "$contents" >&2; fi
scripts/memory-library.sh "$(uname -m)" "$contents/Frameworks/libdaymark_memory.dylib" >&2
swift build --target DaymarkCore -j "${JOBS:-2}" >&2
bin="$(swift build --show-bin-path)"
swiftc -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/memory/SourceRecall.swift -lsqlite3 -o "$contents/MacOS/recall"

# Only this fresh home may receive a verified model copy. The helper is a
# child process over pipes. Neither program needs a listening socket.
env -i PATH=/usr/bin:/bin HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home" \
    TMPDIR="$scratch" DAYMARK_DATABASE="$scratch/unused.sqlite" \
    /usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
    "$contents/MacOS/recall" "$scratch" "$model"
