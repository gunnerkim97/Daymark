#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --target DaymarkCore -j "${JOBS:-3}"
bin="$(swift build -c release --show-bin-path)"
swiftc -O -D INCREMENTAL -parse-as-library -I "$bin/Modules" "$bin"/DaymarkCore.build/*.o scripts/WorkspaceBench.swift scripts/WorkspaceSearchBench.swift -lsqlite3 -o .build/benchmark
.build/benchmark "${1:-10000}" "${2:-}"
