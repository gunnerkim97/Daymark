#!/bin/bash
# Synthetic cross-session check. No model calls, account access or live workspace.
set -euo pipefail
cd "$(dirname "$0")/.."
folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT
export DAYMARK_DATABASE="$folder/isolated.sqlite"
swift build --target DaymarkCore -j "${JOBS:-2}"
bin="$(swift build --show-bin-path)"
if [[ -z "${DAYMARK_TEST_MEMORY_LIBRARY:-}" ]]; then
    scripts/memory-library.sh
    export DAYMARK_TEST_MEMORY_LIBRARY="$bin/libdaymark_memory.dylib"
fi
swiftc -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/memory/SessionRevisit.swift -lsqlite3 -o "$bin/daymark-session-study"
"$bin/daymark-session-study"
