#!/bin/bash
# Link the production parsers, prompts and checks into a stateless fixture adapter.
set -euo pipefail
cd "$(dirname "$0")/../.."
out="$PWD/.build/answer-study"
mkdir -p "$out"
scripts/memory-library.sh "$(uname -m)" "$out/libdaymark_memory.dylib"
swift build --target DaymarkCore -j "${JOBS:-3}"
bin="$(swift build --show-bin-path)"
swiftc -swift-version 5 -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/memory/AnswerStudy.swift -lsqlite3 -o "$out/driver"
