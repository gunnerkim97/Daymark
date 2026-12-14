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
python3 -B Tests/CLI/briefing.py "$DAYMARKCTL"
python3 -B Tests/CLI/recurrence.py "$DAYMARKCTL"
python3 -B Tests/CLI/agent_thread.py "$DAYMARKCTL"
python3 -B Tests/CLI/worker_status.py "$DAYMARKCTL"
python3 -B Tests/CLI/path.py "$DAYMARKCTL"
python3 -B Tests/CLI/reschedule.py "$DAYMARKCTL"
python3 -B Tests/CLI/decisions.py "$DAYMARKCTL"
python3 -B Tests/CLI/map.py "$DAYMARKCTL"
python3 -B Tests/CLI/progress.py "$DAYMARKCTL"
python3 -B Tests/CLI/reading_queue.py "$DAYMARKCTL"
python3 -B Tests/CLI/playbook.py "$DAYMARKCTL"
python3 -B Tests/CLI/comparison.py "$DAYMARKCTL"
