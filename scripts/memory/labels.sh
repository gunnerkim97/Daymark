#!/bin/bash
# Synthetic, text-only label discovery under a shared project task.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build
scratch="$(mktemp -d "$PWD/.build/memory-labels.XXXXXXXX")"
cleanup_label_study() {
    if [[ -d "$scratch" && ! -L "$scratch" ]]; then rm -r -- "$scratch"; fi
}
trap cleanup_label_study EXIT
mkdir -p "$scratch/MacOS"
scripts/memory-library.sh "$(uname -m)" "$scratch/Frameworks/libdaymark_memory.dylib"
swift build -c release --target DaymarkCore -j "${JOBS:-2}"
bin="$(swift build -c release --show-bin-path)"
swiftc -O -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/memory/LabelStudy.swift -lsqlite3 -o "$scratch/MacOS/labels"
export DAYMARK_DATABASE="$scratch/unused.sqlite" TMPDIR="$scratch"
unset DAYMARK_TEST_MEMORY_LIBRARY DAYMARK_TEST_QWEN DAYMARK_E5_PORT DAYMARK_E5_FIXTURE
"$scratch/MacOS/labels"
