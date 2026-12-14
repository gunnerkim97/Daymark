#!/bin/bash
# Exercise the native review sheet with a blank preview workspace and its own
# one-shot IPv4 loopback server. No saved connections or credentials are used.
set -euo pipefail
cd "$(dirname "$0")/.."
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/daymark-extraction.XXXXXXXX")"
cleanup_memory_extraction_logs() {
    rm -f "$sandbox/light.log" "$sandbox/dark.log"
    rmdir "$sandbox"
}
trap cleanup_memory_extraction_logs EXIT
export DAYMARK_DATABASE="$sandbox/unused.sqlite"
export DAYMARK_EMPTY=1 DAYMARK_EXTRACTION_CHECKS=1
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build -j "${JOBS:-2}" --product Daymark
fi
export SKIP_BUILD=1
for style in light dark; do
    if [[ "$style" == dark ]]; then export DAYMARK_DARK=1; else export DAYMARK_DARK=0; fi
    scripts/preview.sh "memory-extraction-$style" 1220 832 | tee "$sandbox/$style.log"
    grep -q '^Memory extraction interaction checks passed\.$' "$sandbox/$style.log"
done
