#!/bin/bash
# Reproduce the actual local Memory workspace path. All input is synthetic.
set -euo pipefail
cd "$(dirname "$0")/../.."
usage() {
    echo "Usage: scripts/memory/study.sh scale COUNT | text | apple | e5 | qwen LLAMA_SERVER GGUF [--development]" >&2
    exit 2
}
(( $# > 0 )) || usage
mode="$1"; shift
fixture="holdout.json"
opts=(--holdout)
if (( $# > 0 )) && [[ "${!#}" == --development ]]; then
    fixture="relevance.json"; opts=()
    set -- "${@:1:$#-1}"
fi
study=BriefingStudy
case "$mode" in
    scale) (( $# == 1 )) || usage; [[ "$1" =~ ^[0-9]+$ ]] || usage; study=WorkspaceScale ;;
    text|apple) (( $# == 0 )) || usage ;;
    e5)
        (( $# == 0 )) || usage
        if [[ ! -x .build/e5/venv/bin/python ]]; then
            echo "Prepare the optional E5 model with scripts/embeddings/prepare-e5.sh first." >&2
            exit 1
        fi ;;
    qwen) (( $# == 2 )) || usage ;;
    *) usage ;;
esac

mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/memory-study.XXXXXXXX")"
cleanup_memory_study() {
    if [[ -d "$scratch" && ! -L "$scratch" ]]; then rm -r -- "$scratch"; fi
}
trap cleanup_memory_study EXIT
mkdir -p "$scratch/MacOS"
scripts/memory-library.sh "$(uname -m)" "$scratch/Frameworks/libdaymark_memory.dylib"
swift build --target DaymarkCore -j "${JOBS:-2}" -c release
bin="$(swift build -c release --show-bin-path)"
swiftc -O -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    "scripts/memory/$study.swift" -lsqlite3 -o "$scratch/MacOS/briefings"
export DAYMARK_DATABASE="$scratch/unused.sqlite" TMPDIR="$scratch"
unset DAYMARK_E5_PORT DAYMARK_E5_FIXTURE DAYMARK_TEST_QWEN DAYMARK_TEST_MEMORY_LIBRARY
case "$mode" in
    scale) /usr/bin/time -l "$scratch/MacOS/briefings" "$1" ;;
    text|apple) /usr/bin/time -l "$scratch/MacOS/briefings" 0 "scripts/embeddings/$fixture" "$mode" ;;
    e5) .build/e5/venv/bin/python -I -B scripts/embeddings/serve-e5.py --evaluate --briefings ${opts[@]+"${opts[@]}"} ;;
    qwen) python3 -I -B scripts/embeddings/evaluate-llama.py "$@" --briefings ${opts[@]+"${opts[@]}"} ;;
esac
