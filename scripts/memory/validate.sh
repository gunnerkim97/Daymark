#!/bin/bash
# Inspect project-scoped retrieval using only bundled synthetic notes.
set -euo pipefail
cd "$(dirname "$0")/../.."

usage() {
    echo 'Usage: scripts/memory/validate.sh text | qwen LLAMA_SERVER GGUF [--development]' >&2
    exit 2
}
(( $# >= 1 )) || usage
mode="$1"
shift
fixture="validation.json"
if (( $# > 0 )) && [[ "${!#}" == "--development" ]]; then
    fixture="development.json"
    set -- "${@:1:$#-1}"
fi
case "$mode:$#" in
    text:0|qwen:2) ;;
    *) usage ;;
esac

mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/memory-validation.XXXXXXXX")"
cleanup_validation() {
    if [[ -d "$scratch" && ! -L "$scratch" ]]; then rm -r -- "$scratch"; fi
}
trap cleanup_validation EXIT

mkdir -p "$scratch/MacOS"
scripts/memory-library.sh "$(uname -m)" "$scratch/Frameworks/libdaymark_memory.dylib"
build="${STUDY_BUILD:-release}"
[[ "$build" == debug || "$build" == release ]] || usage
swift build -c "$build" --target DaymarkCore -j "${JOBS:-2}"
bin="$(swift build -c "$build" --show-bin-path)"
swiftc -O -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/memory/MemoryValidation.swift -lsqlite3 -o "$scratch/MacOS/briefings"
export DAYMARK_DATABASE="$scratch/unused.sqlite" TMPDIR="$scratch"
unset DAYMARK_TEST_MEMORY_LIBRARY DAYMARK_TEST_QWEN DAYMARK_E5_PORT DAYMARK_E5_FIXTURE
shasum -a 256 "scripts/memory/$fixture"
cp "scripts/memory/$fixture" "$scratch/cases.json"

if [[ "$mode" == text ]]; then
    /usr/bin/time -l "$scratch/MacOS/briefings" 0 "$fixture" text
else
    # Existing launcher verifies the model checksum and obtains an ephemeral
    # port from its own server process. The executable reads our local copy.
    python3 -I -B scripts/embeddings/evaluate-llama.py "$@" --briefings
fi
