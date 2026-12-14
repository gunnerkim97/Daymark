#!/bin/bash
# Render native windows from disposable fixtures. For release use a debug build
# of this checkout with the matching Rust library next to the executable.
set -euo pipefail
cd "$(dirname "$0")/.."
bin="${DAYMARK_TOUR_BIN:-$PWD/.build/debug/Daymark}"
[[ -x "$bin" ]] || { echo "Build Daymark in debug mode first." >&2; exit 2; }
mkdir -p .build
dest="$(mktemp -d "$PWD/.build/daymark-tour.XXXXXXXX")"
printf '%s\n' "$dest"
for mode in light dark; do
    appearance=0; navigation=sidebar
    if [[ "$mode" == dark ]]; then appearance=1; navigation=horizontal; fi
    mkdir "$dest/$mode"
    for pages in \
        dashboard,tasks,planner,focus,review,library,research,agents,routines,projects,briefing,workspaceMap,forecast,habits,goals,settings \
        canvas,people,proposals,proofs,tables,rehearsal,desks,show,questions,drafts,listening,transforms \
        writing,packs,diary,watchlist,workshop,claims,dispatch,updates \
        paperReturn,before,days,figures,briefReview,trials,planB,returnWindows,waits \
        memory; do
        echo "Rendering $mode $pages"
        paper=0; memory=0
        if [[ "$pages" == memory ]]; then memory=1; fi
        if [[ "$pages" == paperReturn* ]]; then paper=1; fi
        env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 \
            DAYMARK_PREVIEW="$dest/$mode" DAYMARK_WIDTH=1220 DAYMARK_HEIGHT=848 \
            DAYMARK_LAYOUT="$navigation" DAYMARK_DARK="$appearance" DAYMARK_PAGES="$pages" \
            DAYMARK_RUNS=1 DAYMARK_PAPER_FIXTURE="$paper" DAYMARK_MEMORY_FIXTURE="$memory" "$bin"
    done
done
echo "To generate the guide, run python3 scripts/tour/build.py '$dest'"
