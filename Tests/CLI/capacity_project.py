"""Exercise the worker capacity adapter on a disposable Daymark project."""
from contextlib import closing
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
from unittest.mock import patch
from uuid import uuid4

if not Path(__file__).with_name("task_inputs.py").is_file():
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Integrations/daymark-worker-review/scripts"))
from task_inputs import load_project


def check(cli, temp):
    db = temp / "작업 #1 ? 100%.sqlite"
    os.environ.update(HOME=str(temp), CFFIXED_USER_HOME=str(temp), TMPDIR=str(temp), DAYMARK_DATABASE=str(db))

    def run(group, action, **args):
        proc = subprocess.run([str(cli), group, action, "--json", "-"], input=json.dumps(args).encode(),
                              capture_output=True, timeout=20, check=True)
        return json.loads(proc.stdout)

    project = str(uuid4())

    def reject(message, scope=None, memory=4096, titles=False):
        try:
            load_project(cli, scope or project, memory, titles)
        except ValueError as problem:
            assert message.lower() in str(problem).lower(), problem
            assert str(temp) not in str(problem) and project not in str(problem)
        else:
            raise AssertionError("Invalid work reached the scheduler.")

    reject("existing")
    assert not db.exists()
    db.touch()
    reject("existing")
    assert db.stat().st_size == 0
    db.unlink()

    # The CLI initializes databases even for read commands. A stray path must
    # never reach it or have its contents or permissions changed.
    def reject_foreign():
        db.chmod(0o644)
        before = (db.read_bytes(), db.stat().st_mode, set(temp.iterdir()))
        with patch("task_inputs.subprocess.run") as launch:
            reject("existing")
            launch.assert_not_called()
        assert before == (db.read_bytes(), db.stat().st_mode, set(temp.iterdir()))
        db.unlink()

    db.write_bytes(b"private document" * 16)
    reject_foreign()
    with closing(sqlite3.connect(db)) as unrelated:
        unrelated.execute("CREATE TABLE unrelated (secret TEXT)")
    reject_foreign()
    with closing(sqlite3.connect(db)) as lookalike:
        lookalike.execute("CREATE TABLE records (seq INTEGER PRIMARY KEY, kind TEXT, id TEXT, json BLOB)")
        lookalike.execute("CREATE INDEX records_recent ON records(kind,seq DESC)")
    reject_foreign()

    project = run("project", "add", name="Catalogue")["id"]
    other = run("project", "add", name="Unrelated")["id"]
    reject("1 to 50")
    reject("active project", str(uuid4()))
    reject("valid project", "malformed")
    reject("positive", memory=True)
    reject("positive", memory=0)
    reject("positive", memory=16_777_217)
    reject("explicit", titles="yes")

    def task(title, minutes, after=None, scope=None):
        return run("task", "add", project=scope or project, title=title, duration=minutes,
                   prerequisites=after or [], notes="PERSONAL NOTES", tags=["private-tag"])["id"]

    a = task("초안", 12)
    b = task("초안", 18)
    c = task("Approve", 10, [a, b])
    d = task("Print", 20, [a, c])
    secret = task("OUTSIDE TITLE", 41, scope=other)
    run("task", "update", id=a, stage="doing")
    before = run("task", "list", project=project, status="all")
    jobs = load_project(cli, project.lower(), 1536)
    assert jobs == load_project(cli, project.upper(), 1536)
    assert [job["id"] for job in jobs] == ["T1", "T2", "T3", "T4"]
    assert all(set(job) == {"id", "minutes", "memoryMiB", "after"} and job["memoryMiB"] == 1536 for job in jobs)
    assert all(word not in json.dumps(jobs) for word in (a, b, c, d, secret, project, "PERSONAL", "private-tag"))
    index = {job["minutes"]: job for job in jobs}
    assert not index[12]["after"] and not index[18]["after"]
    assert set(index[10]["after"]) == {index[12]["id"], index[18]["id"]}
    assert set(index[20]["after"]) == {index[12]["id"], index[10]["id"]}
    titled = load_project(cli, project, 1536, include_titles=True)
    assert sorted(job.pop("title") for job in titled) == sorted(["초안", "초안", "Approve", "Print"])
    assert titled == jobs and before == run("task", "list", project=project, status="all")

    # Simulate a damaged response or a concurrent change, without mutating the workspace.
    original = subprocess.run
    for fault in ("absent", "outside", "cycle", "changed"):
        reads = 0

        def altered(command, **kwargs):
            nonlocal reads
            fields = json.loads(kwargs["input"])
            if command[1:3] == ["project", "summary"]:
                assert fields["id"] == project
            else:
                assert command[1:3] == ["task", "list"] and fields["project"] == project
            answer = original(command, **kwargs)
            if command[1] == "task":
                reads += 1
                data = json.loads(answer.stdout)
                row = next(entry for entry in data["items"] if entry["id"] == a)
                if fault == "absent":
                    del row["duration"]
                elif fault == "outside":
                    row["projectID"] = other
                elif fault == "cycle":
                    row["prerequisites"] = [c]
                elif fault == "changed" and reads == 2:
                    row["version"] = "another revision"
                answer.stdout = json.dumps(data).encode()
            return answer

        with patch("task_inputs.subprocess.run", side_effect=altered):
            reject({"absent": "estimate", "cycle": "circular"}.get(fault, "changed"))

    run("task", "complete", id=a)
    index = {job["minutes"]: job for job in load_project(cli, project, 512)}
    assert 12 not in index and index[10]["after"] == [index[18]["id"]] and index[20]["after"] == [index[10]["id"]]
    run("task", "update", id=b, stage="hold")
    reject("on hold")
    run("task", "update", id=b, stage="todo", prerequisites=[secret])
    reject("outside")
    run("task", "complete", id=secret)
    reject("outside")
    run("task", "update", id=b, prerequisites=[])
    run("project", "update", id=project, archived=True)
    reject("active")
    run("project", "update", id=project, archived=False)

    for i in range(47):
        task(f"Job {i}", i + 1)
    assert len(load_project(cli, project, 256)) == 50
    task("One too many", 5)
    reject("1 to 50")
    print("Capacity project passed scope, stable anonymous labels, dependency links, stale records and bounds.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="daymark-capacity-") as scratch:
        check(Path(sys.argv[1]).resolve(), Path(scratch))
