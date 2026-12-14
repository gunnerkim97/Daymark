#!/bin/bash
# Check a graph path, worker review and next briefing in temporary workspaces.
set -euo pipefail
cd "$(dirname "$0")/.."
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/daymark-practice.XXXXXXXX")"
cleanup_check_logs() {
    rm -f "$sandbox/light.log" "$sandbox/dark.log"
    rmdir "$sandbox"
}
trap cleanup_check_logs EXIT
export DAYMARK_DATABASE="$sandbox/unused.sqlite"
export DAYMARK_EMPTY=1 DAYMARK_PAGES=dashboard DAYMARK_PRACTICE_CHECKS=1
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build -j "${JOBS:-2}" --product Daymark
fi
export SKIP_BUILD=1
for style in light dark; do
    if [[ "$style" == dark ]]; then
        export TZ=America/New_York DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal
        width=610 height=555
    else
        export TZ=Asia/Seoul DAYMARK_DARK=0 DAYMARK_LONG=0 DAYMARK_LAYOUT=automatic
        width=1220 height=832
    fi
    scripts/preview.sh "memory-practice-$style" "$width" "$height" | tee "$sandbox/$style.log"
    grep -q '^Memory practice checks passed\.$' "$sandbox/$style.log"
done
