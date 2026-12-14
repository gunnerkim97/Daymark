#!/bin/bash
# Offline with an installed local model. Uses only a new loopback port.
set -euo pipefail
cd "$(dirname "$0")/../.."
if [[ "${1:-}" == "--llama" ]]; then
    shift
    mkdir -p .build/e5
    command=(python3 -I -B scripts/embeddings/evaluate-llama.py)
else
    if [[ ! -x .build/e5/venv/bin/python ]]; then
        echo "Run scripts/embeddings/prepare-e5.sh first." >&2
        exit 1
    fi
    command=(.build/e5/venv/bin/python -I -B scripts/embeddings/serve-e5.py --evaluate)
fi
swift build -c release --target DaymarkCore -j 2
bin="$(swift build -c release --show-bin-path)"
swiftc -O -j 2 -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/embeddings/Benchmark.swift -lsqlite3 -o .build/e5/benchmark
scratch="$(mktemp -d "$PWD/.build/e5/test.XXXXXXXX")"
cleanup_benchmark_directory() {
    if [[ -d "$scratch" && ! -L "$scratch" ]]; then rm -r -- "$scratch"; fi
}
trap cleanup_benchmark_directory EXIT
export DAYMARK_DATABASE="$scratch/unused.sqlite"
export TMPDIR="$scratch"
"${command[@]}" "$@"
