#!/bin/bash
# Exercise the native review sheet with a blank preview workspace and local
# test notes. No saved connections or credentials are used.
set -euo pipefail
cd "$(dirname "$0")/.."
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/daymark-origin.XXXXXXXX")"
cleanup_memory_origin_logs() {
    rm -f "$sandbox/light.log" "$sandbox/dark.log"
    rmdir "$sandbox"
}
trap cleanup_memory_origin_logs EXIT
export DAYMARK_DATABASE="$sandbox/unused.sqlite"
export DAYMARK_EMPTY=1 DAYMARK_ORIGIN_CHECKS=1
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build -j "${JOBS:-2}" --product Daymark
fi
export SKIP_BUILD=1
for style in light dark; do
    if [[ "$style" == dark ]]; then export DAYMARK_DARK=1; else export DAYMARK_DARK=0; fi
    scripts/preview.sh "memory-origin-$style" 1220 832 | tee "$sandbox/$style.log"
    grep -q '^Memory origin interaction checks passed\.$' "$sandbox/$style.log"
done
