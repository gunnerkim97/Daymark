#!/bin/bash
# Exercise only synthetic workspaces in invisible native preview windows.
set -euo pipefail
cd "$(dirname "$0")/.."
sandbox="$(mktemp -d "${TMPDIR:-/tmp}/daymark-brief-check.XXXXXXXX")"
cleanup_brief_preview() {
    rm -f "$sandbox/light.log" "$sandbox/dark.log"
    rmdir "$sandbox"
}
trap cleanup_brief_preview EXIT
export DAYMARK_DATABASE="$sandbox/unused.sqlite" DAYMARK_EMPTY=1 DAYMARK_BRIEF_REVIEW_CHECKS=1 DAYMARK_PAGES=dashboard
if [[ "${SKIP_BUILD:-0}" != 1 ]]; then
    scripts/memory-library.sh
    swift build -j "${JOBS:-2}" --product Daymark
fi
export SKIP_BUILD=1
for style in light dark; do
    if [[ "$style" == dark ]]; then
        export DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal
        size=(610 555)
    else
        export DAYMARK_DARK=0 DAYMARK_LONG=0 DAYMARK_LAYOUT=sidebar
        size=(1220 832)
    fi
    scripts/preview.sh "brief-review-$style" "${size[@]}" | tee "$sandbox/$style.log"
    grep -q '^Brief review interaction checks passed\.$' "$sandbox/$style.log"
done
