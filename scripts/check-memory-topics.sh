#!/bin/bash
# Requires the English NaturalLanguage contextual model on the test Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/daymark-topics.XXXXXXXX")"
cleanup_topic_logs() {
    rm -f "$sandbox/wide.log" "$sandbox/narrow.log" "$sandbox/atlas.log"
    rmdir "$sandbox"
}
trap cleanup_topic_logs EXIT
export DAYMARK_DATABASE="$sandbox/unused.sqlite"
export DAYMARK_EMPTY=1 DAYMARK_PAGES=dashboard
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build -j "${JOBS:-2}" --product Daymark
fi
export SKIP_BUILD=1
DAYMARK_TOPIC_CHECKS=1 DAYMARK_LONG=0 DAYMARK_DARK=0 DAYMARK_LAYOUT=vertical \
    scripts/preview.sh topics-light 1220 832 | tee "$sandbox/wide.log"
DAYMARK_TOPIC_CHECKS=1 DAYMARK_LONG=1 DAYMARK_DARK=1 DAYMARK_LAYOUT=horizontal \
    scripts/preview.sh topics-dark 610 555 | tee "$sandbox/narrow.log"
for file in wide narrow; do
    grep -q '^Memory topic map checks passed\.$' "$sandbox/$file.log"
done
DAYMARK_ATLAS_FIND_CHECKS=1 scripts/preview.sh atlas-regress 1080 840 | tee "$sandbox/atlas.log"
grep -q '^Memory atlas interaction checks passed\.$' "$sandbox/atlas.log"
