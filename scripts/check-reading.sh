#!/bin/bash
# Exercise the linked Reading widget and queue together in a disposable preview.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build -j "${JOBS:-4}" --product Daymark
fi
export SKIP_BUILD=1 DAYMARK_READING_CHECKS=1 DAYMARK_PAGES=dashboard DAYMARK_RUNS=1
export DAYMARK_INTERACTIONS=0 DAYMARK_EMPTY=0 DAYMARK_LONG=0
for style in light dark; do
    if [[ "$style" == dark ]]; then
        export DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal
    else
        export DAYMARK_DARK=0 DAYMARK_LAYOUT=automatic
    fi
    scripts/preview.sh "reading-$style" 1220 1000 |
        awk '{print} /^Reading and widget checks passed\.$/{passed=1} END{exit !passed}'
done
