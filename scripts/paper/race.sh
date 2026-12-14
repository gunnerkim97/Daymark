#!/bin/bash
# Only synthetic tasks and a generated scan in a temporary database.
set -euo pipefail
cd "$(dirname "$0")/../.."
run="$(mktemp -d "${TMPDIR:-/tmp}/daymark-paper-race.XXXXXXXX")"
cleanup_paper_race() {
    rm -f "$run/experiment"
    rmdir "$run"
}
trap cleanup_paper_race EXIT
export DAYMARK_DATABASE="$run/unused.sqlite"
swift build --target DaymarkCore -j "${JOBS:-2}"
bin="$(swift build --show-bin-path)"
swiftc -parse-as-library -O -D DEBUG -I "$bin/Modules" \
    "$bin"/DaymarkCore.build/*.swift.o \
    Sources/Daymark/Modules/PaperReturnDocument.swift \
    Sources/Daymark/Modules/PaperReturnFile.swift \
    Sources/Daymark/Platform/PaperReturnMarking.swift \
    scripts/paper/Race.swift -lsqlite3 -o "$run/experiment"
"$run/experiment"
