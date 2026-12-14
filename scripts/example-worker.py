#!/usr/bin/env python3
"""An example cooperating worker. No network, model, automation or shell.

Run with --help. Only the local Daymark workspace selected by the caller
is changed. The example never executes reply text. A real worker should
apply a validated choice to its own domain and report progress separately.
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
import time

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--cli", default=os.environ.get("DAYMARKCTL", "/Applications/Daymark.app/Contents/MacOS/daymarkctl"))
parser.add_argument("--agent", default="Layout")
parser.add_argument("--job", default="Prepare the book layout")
parser.add_argument("--message", default="What is the finished page size?")
parser.add_argument("--choice", help="Shared choice UUID. Requires --revision.")
parser.add_argument("--revision", help="Exact choice revision UUID from question choices.")
parser.add_argument("--task", help="Task UUID. Required for a choice linked to a project.")
parser.add_argument("--wait", type=int, default=90, help="Seconds to wait. Zero checks once.")
parser.add_argument("--resume", nargs=2, metavar=("RUN_ID", "QUESTION_ID"),
                    help="Collect an existing reply from a previous invocation of this example.")


def run(args):
    def cli(*words):
        result = subprocess.run([str(Path(args.cli).expanduser()), *words],
                                capture_output=True, text=True, timeout=10)
        if result.returncode:
            raise RuntimeError(result.stderr.strip() or "Daymark rejected the request.")
        return json.loads(result.stdout)

    if args.resume:
        run_id, question_id = args.resume
        worker = cli("agent", "show", "--id", run_id)
        if (worker["provider"] != "external" or not worker["title"].startswith("Example / ")
                or not worker.get("acceptsQuestions") or worker["sequence"] != 1 or worker["status"] not in {"blocked", "awaitingWorker"}):
            raise RuntimeError("Resume needs a waiting run from this example.")
    else:
        task = ["--task", args.task] if args.task else []
        choice = ["--choice", args.choice, "--revision", args.revision] if args.choice else []
        worker = cli("agent", "begin", "--agent", args.agent, "--title", "Example / " + args.job, "--questions", "true", *task)
        run_id = worker["id"]
        try:
            post = cli("question", "ask", "--run", run_id, "--sequence", "1", "--message", args.message, *choice)
        except (RuntimeError, OSError, subprocess.TimeoutExpired, ValueError):
            cli("agent", "cancel", "--id", run_id)
            raise
        question_id = post["id"]
    print("Return to this example with --resume", run_id, question_id, flush=True)
    until = time.monotonic() + args.wait
    while True:
        delivery = cli("question", "poll", "--id", question_id, "--run", run_id, "--receive", "true")
        state = delivery["state"]
        if state == "collected":
            # Print the answer as JSON so terminal control characters are escaped.
            print(json.dumps(delivery, ensure_ascii=True))
            summary = "A decline was collected." if delivery.get("declined") else "A reply was collected."
            cli("agent", "report", "--id", run_id, "--sequence", "2", "--status", "completed", "--summary", summary)
            return 0
        if state == "closed":
            print("The worker moved on without a reply.")
            return 0
        remaining = until - time.monotonic()
        if remaining <= 0:
            print("Still waiting. The local question is available in Daymark.")
            return 0
        time.sleep(min(remaining, 3))


if __name__ == "__main__":
    options = parser.parse_args()
    if bool(options.choice) != bool(options.revision):
        parser.error("Include both --choice and --revision, or omit both.")
    if options.wait < 0:
        parser.error("--wait must be zero or positive.")
    try:
        sys.exit(run(options))
    except (OSError, KeyError, ValueError, RuntimeError, subprocess.TimeoutExpired) as exc:
        print(str(exc), file=sys.stderr)
        sys.exit(1)
