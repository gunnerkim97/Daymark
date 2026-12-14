#!/bin/bash
# Only synthetic in-memory input. No workspace or model access.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="${FIGURES_CONFIGURATION:-debug}"
case "$configuration" in
    debug|release) ;;
    *) echo "Use debug or release." >&2; exit 2 ;;
esac
echo "DaymarkCore $configuration"
swift build -c "$configuration" --target DaymarkCore -j "${JOBS:-2}"
bin="$(swift build -c "$configuration" --show-bin-path)"
swiftc -parse-as-library -O -I "$bin/Modules" "$bin"/DaymarkCore.build/*.swift.o \
    scripts/FigureStudy.swift -lsqlite3 -o "$bin/daymark-figures-study"
"$bin/daymark-figures-study"
