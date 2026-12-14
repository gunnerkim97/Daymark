#!/bin/bash
# Debug core, temporary synthetic workspace and no calendar connection.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --target DaymarkCore -j "${JOBS:-2}"
bin="$(swift build --show-bin-path)"
swiftc -parse-as-library -j 1 -O -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/ReturnWindowStudy.swift -lsqlite3 -o "$bin/daymark-return-study"
"$bin/daymark-return-study"
