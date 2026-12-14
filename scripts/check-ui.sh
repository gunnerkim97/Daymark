#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DAYMARK_RUNS=1 DAYMARK_INTERACTIONS=1 DAYMARK_PAGES=dashboard
export DAYMARK_LAYOUT=automatic DAYMARK_EMPTY=0 DAYMARK_DARK=0
scripts/preview.sh interactions 1220 1000
