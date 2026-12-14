#!/usr/bin/env python3
"""Rehearse a bilingual exhibition proof in a new temporary Daymark workspace.

Only the bundled sample is accepted. The database is removed on exit.
No model, agent, Apple Calendar or network connection is needed.
"""
import argparse
from datetime import date, timedelta
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


CAPTURE = ("초판 부수 확인 오늘 15m +강변전시 #인쇄\n"
           "Send the corrected proof tomorrow 30m +강변전시 #print")


def check(condition, message):
    if not condition:
        raise RuntimeError(message)


def rehearse(binary, folder):
    database = folder / "exhibition.sqlite"
    env = dict(os.environ, DAYMARK_DATABASE=str(database))

    def cli(group, action, *args):
        reply = subprocess.run([str(binary), group, action, *args], env=env,
                               stdin=subprocess.DEVNULL, capture_output=True,
                               encoding="utf-8", timeout=15)
        check(reply.returncode == 0, f"{group} {action} failed. {reply.stderr.strip()}")
        return json.loads(reply.stdout)

    # Prove the CLI opened the disposable database before the first write.
    empty = cli("task", "list", "--status", "all")
    check(database.is_file() and not database.is_symlink() and empty["total"] == 0,
          "Could not verify an empty temporary workspace. No project was created.")
    start = cli("workspace", "today")
    today = start["localDay"]
    tomorrow = (date.fromisoformat(today) + timedelta(days=1)).isoformat()
    print(f"Temporary workspace   {today}   {start['timeZone']}")

    # Batch capture expects an existing project. The desktop can create it in Quick Capture.
    project = cli("project", "add", "--name", "강변전시")
    preview = cli("batch", "preview", "--text", CAPTURE)
    rows = preview["items"]
    check(preview["ready"] and preview["selected"] == 2 and
          all(row["projectID"] == project["id"] for row in rows) and
          [(row["title"], row["day"], row["duration"], row["tags"]) for row in rows] == [
              ("초판 부수 확인", today, 15, ["인쇄"]),
              ("Send the corrected proof", tomorrow, 30, ["print"]),
          ], "Capture differed from the two expected tasks. If midnight passed, run again.")
    saved = cli("batch", "apply", "--text", CAPTURE, "--digest", preview["digest"])
    ids = {row["line"]: row["id"] for row in saved["items"]}
    for row in rows:
        print(f"{row['day']}   {row['duration']} min   {row['title']}")

    source = cli("note", "add", "--title", "초판 발주서", "--task", ids[1],
                 "--body", "초판 2만 5천 부")
    proof = cli("note", "add", "--title", "Proof correction", "--task", ids[2],
                "--body", "Change the first printing from 2,500 to 25,000 copies. See [[초판 발주서]].")
    active = cli("workspace", "today")["planned"]
    check([task["id"] for task in active] == [ids[1]], "Expected just the count check today.")
    cli("task", "complete", "--id", ids[1], "--ifVersion", active[0]["version"])

    hours = ["--day", tomorrow, "--start", "10:00", "--end", "12:00", "--skipWeekends", "false"]
    plan = cli("plan", "preview", *hours)
    check([(item["id"], item["day"], item["time"], item["duration"]) for item in plan["changes"]]
          == [(ids[2], tomorrow, "10:00", 30)], "Expected a single half-hour opening at 10:00.")
    cli("plan", "apply", *hours, "--digest", plan["digest"])
    day = cli("plan", "day", "--day", tomorrow)
    check([(b["task"]["id"], b["start"], b["end"]) for b in day["blocks"]] == [(ids[2], 600, 630)]
          and day["bookedMinutes"] == 30, "The saved block differed from the preview.")
    status = cli("project", "summary", "--id", project["id"])
    check((status["completed"], status["total"], status["remainingMinutes"]) == (1, 2, 30),
          "Project progress differed from the completed check and scheduled proof.")
    print(f"{status['name']}   1 of 2 complete   {tomorrow}   10:00–10:30")

    path = cli("graph", "path", "--from", proof["id"], "--to", source["id"])
    check(path["status"] == "found" and path["hops"] == 1 and
          path["edges"][0]["kind"] == "reference" and not path["edges"][0]["isSuggestion"],
          "Expected a written reference from the correction to the Korean order.")
    excerpts = cli("graph", "context", "--task", ids[2], "--characters", "300")["items"]
    check({item["id"]: item["excerpt"] for item in excerpts} ==
          {note["id"]: note["body"] for note in [proof, source]},
          "The proof task should lead to both the correction and the original order.")
    for item in excerpts:
        print(f"{item['title']}   {item['excerpt']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cli", type=Path, help="Path to a trusted daymarkctl executable",
                        default=Path("/Applications/Daymark.app/Contents/MacOS/daymarkctl"))
    binary = parser.parse_args().cli.expanduser().resolve()
    if binary.name != "daymarkctl" or not binary.is_file() or not os.access(binary, os.X_OK):
        parser.error(f"Cannot run {binary}. Pass --cli /path/to/daymarkctl.")
    try:
        with TemporaryDirectory(prefix="daymark-first-project-") as folder:
            rehearse(binary, Path(folder).resolve())
    except (RuntimeError, OSError, ValueError, KeyError, TypeError, IndexError, subprocess.TimeoutExpired) as error:
        parser.exit(1, f"First project stopped. {error}\n")
    print("Verified the project, schedule and source link. Removed the temporary workspace.")


if __name__ == "__main__":
    main()
