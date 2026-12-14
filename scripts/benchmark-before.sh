#!/bin/bash
# Debug core, generated records and no provider calls.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --target DaymarkCore -j "${JOBS:-2}"
bin="$(swift build --show-bin-path)"
swiftc -parse-as-library -j 1 -O -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/BeforeStudy.swift -lsqlite3 -o "$bin/daymark-before-study"
"$bin/daymark-before-study" "${1:-10000}"
