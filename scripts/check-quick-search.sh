#!/bin/bash
# Exercise native events on invisible disposable preview windows only.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build -j "${JOBS:-3}" --product Daymark
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/daymark-quick-search.XXXXXXXX")"
trap 'rm -f "$scratch"/{light,dark}.log; rmdir "$scratch"' EXIT
export DAYMARK_DATABASE="$scratch/unused.sqlite" SKIP_BUILD=1
export DAYMARK_QUICK_SEARCH_CHECKS=1 DAYMARK_PAGES=dashboard DAYMARK_EMPTY=0
for style in light dark; do
    if [[ "$style" == dark ]]; then export DAYMARK_DARK=1; else export DAYMARK_DARK=0; fi
    scripts/preview.sh "quick-search-$style" 1220 832 | tee "$scratch/$style.log"
    grep -q '^Quick search interaction checks passed\.$' "$scratch/$style.log"
done
