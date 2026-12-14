#!/bin/bash
# In-memory Swift fixture. No live workspace or model dependency.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${BRIEF_CONFIGURATION:-release}"
case "$configuration" in
    debug|release) ;;
    *) echo "Use debug or release." >&2; exit 2 ;;
esac
echo "DaymarkCore $configuration"
swift build -c "$configuration" --target DaymarkCore -j "${JOBS:-2}"
bin="$(swift build -c "$configuration" --show-bin-path)"
swiftc -parse-as-library -O -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/BriefReviewStudy.swift -lsqlite3 -o "$bin/daymark-brief-study"
"$bin/daymark-brief-study"
