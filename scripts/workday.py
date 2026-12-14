"""Run two independent local schedulers against one isolated, real-time workspace.

An optional engineering check for wake and overlap behavior. No agent or online jobs.
Usage: python3 scripts/workday.py .build/debug/daymarkctl --minutes 75
"""
import argparse
import concurrent.futures
import datetime as dt
import json
import os
import pathlib
import shutil
import sqlite3
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("binary", type=pathlib.Path)
parser.add_argument("--minutes", type=int, default=75)
args = parser.parse_args()
if not 1 <= args.minutes <= 720:
    parser.error("Use 1 to 720 minutes.")

with tempfile.TemporaryDirectory(prefix="daymark-workday-") as root:
    binary = shutil.copy2(args.binary, root)
    path = str(pathlib.Path(root) / "isolated.sqlite")
    env = dict(os.environ, DAYMARK_DATABASE=path)

    def run(*command):
        return json.loads(subprocess.check_output([binary, *command], env=env, timeout=15))

    def log(*values):
        print(dt.datetime.now().isoformat(timespec="seconds"), *values, flush=True)

    run("task", "add", "--title", "Test morning brief", "--day", "today")
    interval = min(5, max(1, args.minutes // 3))
    schedule = run("routine", "add", "--title", "Day plan", "--action", "dayPlan",
                   "--interval", str(interval))
    log("First scheduled run", schedule["nextRun"])
    end = time.time() + args.minutes * 60
    checks = 0
    with sqlite3.connect(path) as db, concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        def count(kind):
            return db.execute("SELECT count(*) FROM records WHERE kind=?", (kind,)).fetchone()[0]

        while time.time() <= end:
            def tick(_):
                return run("routine", "tick")
            before = count("routineRun")
            deadline = json.loads(db.execute("SELECT json FROM records WHERE kind='routine'").fetchone()[0])["nextRun"]
            delta = dt.datetime.fromisoformat(deadline.replace("Z", "+00:00")).timestamp() - time.time()
            for result in pool.map(tick, [1,2]):
                assert result["checked"] and not result["models"]
            checks += 1
            after = count("routineRun")
            assert before <= after <= before + 1
            if delta <= -1:
                assert after == before + 1, "Both workers missed due work"
            assert count("note") == after, "Each successful run must have one note"
            assert count("agentRun") == 0
            if after > before:
                log("Committed digest", after, "with two workers racing", "after", checks, "checks")
            left = end - time.time()
            if left <= 0:
                break
            time.sleep(min(60, left))
        log("Finished", checks, "checks", count("routineRun"), "digests", db.execute("PRAGMA integrity_check").fetchone())
