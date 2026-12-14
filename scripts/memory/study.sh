#!/bin/bash
# Reproduce the actual local Memory workspace path. All input is synthetic.
set -euo pipefail
cd "$(dirname "$0")/../.."
usage() {
    echo "Usage: scripts/memory/study.sh scale COUNT | examples | topics | priorities | text | apple | e5 | local GGUF | qwen LLAMA_SERVER GGUF [--development]" >&2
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
    priorities) (( $# == 0 )) || usage; study=PriorityStudy ;;
    examples) (( $# == 0 )) || usage; study=ExampleStudy ;;
    topics) (( $# == 0 )) || usage; study=TopicStudy ;;
    text|apple) (( $# == 0 )) || usage ;;
    e5)
        (( $# == 0 )) || usage
        if [[ ! -x .build/e5/venv/bin/python ]]; then
            echo "Prepare the optional E5 model with scripts/embeddings/prepare-e5.sh first." >&2
            exit 1
        fi ;;
    qwen) (( $# == 2 )) || usage ;;
    local) (( $# == 1 )) && [[ -f "$1" && "$(uname -m)" == arm64 ]] || usage ;;
    *) usage ;;
esac

mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/memory-study.XXXXXXXX")"
cleanup_memory_study() {
    if [[ -d "$scratch" && ! -L "$scratch" ]]; then rm -r -- "$scratch"; fi
}
trap cleanup_memory_study EXIT
contents="$scratch"
if [[ "$mode" == local ]]; then
    contents="$scratch/Study.app/Contents"
    unset DAYMARK_SIGN_IDENTITY DAYMARK_NOTARY_PROFILE
    scripts/embeddings/native/build-helper.sh "$contents"
fi
mkdir -p "$contents/MacOS"
scripts/memory-library.sh "$(uname -m)" "$contents/Frameworks/libdaymark_memory.dylib"
swift build --target DaymarkCore -j "${JOBS:-2}" -c release
bin="$(swift build -c release --show-bin-path)"
swiftc -O -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    "scripts/memory/$study.swift" -lsqlite3 -o "$contents/MacOS/briefings"
export DAYMARK_DATABASE="$scratch/unused.sqlite" TMPDIR="$scratch"
unset DAYMARK_E5_PORT DAYMARK_E5_FIXTURE DAYMARK_TEST_QWEN DAYMARK_TEST_MEMORY_LIBRARY
case "$mode" in
    local)
        mkdir -p "$scratch/home/Library/Application Support"
        export HOME="$scratch/home" CFFIXED_USER_HOME="$scratch/home"
        export DAYMARK_MODEL_STUDY_FILE="$1" DAYMARK_MODEL_STUDY_ROOT="$scratch"
        /usr/bin/time -l "$contents/MacOS/briefings" 0 "scripts/embeddings/$fixture" local ;;
    examples)
        swift build -j "${JOBS:-2}" -c release --product daymarkctl
        cp "$bin/daymarkctl" "$contents/MacOS/daymarkctl"
        /usr/bin/time -l "$contents/MacOS/briefings" "$contents/MacOS/daymarkctl" ;;
    topics|priorities) /usr/bin/time -l "$scratch/MacOS/briefings" ;;
    scale) /usr/bin/time -l "$scratch/MacOS/briefings" "$1" ;;
    text|apple) /usr/bin/time -l "$scratch/MacOS/briefings" 0 "scripts/embeddings/$fixture" "$mode" ;;
    e5) .build/e5/venv/bin/python -I -B scripts/embeddings/serve-e5.py --evaluate --briefings ${opts[@]+"${opts[@]}"} ;;
    qwen) python3 -I -B scripts/embeddings/evaluate-llama.py "$@" --briefings ${opts[@]+"${opts[@]}"} ;;
esac
