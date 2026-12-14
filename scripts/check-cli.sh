#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DAYMARKCTL:-}" ]]; then
    swift build --product daymarkctl -j "${JOBS:-4}"
    DAYMARKCTL="$(swift build --show-bin-path)/daymarkctl"
fi
python3 Tests/CLI/integration.py "$DAYMARKCTL"
python3 Tests/CLI/agent_hooks.py "$DAYMARKCTL"
python3 -B Tests/CLI/recall.py "$DAYMARKCTL"
python3 -B Tests/CLI/project_plans.py "$DAYMARKCTL"
python3 -B Tests/CLI/routine_feeds.py "$DAYMARKCTL"
