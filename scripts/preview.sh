#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build -j 4 --product Daymark
fi
export DAYMARK_PREVIEW="$PWD/.audit/${1:-desktop}"
export DAYMARK_WIDTH="${2:-1220}" DAYMARK_HEIGHT="${3:-832}"
mkdir -p "$DAYMARK_PREVIEW"
.build/debug/Daymark
