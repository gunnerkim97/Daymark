"""Protect unrelated files from CLI initialization in all four portable commands."""
from contextlib import closing
import importlib.util
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
from tempfile import TemporaryDirectory
from unittest.mock import patch
from uuid import uuid4


ROOT = Path(__file__).resolve().parents[2] / "Integrations"


def check(cli, folder):
    # Each skill must also work when copied without its sibling directories.
    def portable(skill):
        source = ROOT / ("daymark-" + skill) / "scripts"
        return shutil.copytree(source, folder / skill / "scripts")

    handoff, day, worker = map(portable, ("handoff", "day-review", "worker-review"))
    assert len({(d / "daymark_workspace.py").read_bytes() for d in (handoff, day, worker)}) == 1
    database = folder / "data" / "개인 기록 #1 ? 100%.sqlite"
    database.parent.mkdir()
    env = dict(os.environ, HOME=str(folder), CFFIXED_USER_HOME=str(folder), TMPDIR=str(folder),
               DAYMARK_DATABASE=str(database), PYTHONDONTWRITEBYTECODE="1")
    env.pop("PYTHONPATH", None)

    def invoke(script, *args):
        return subprocess.run([sys.executable, "-B", script, "--cli", cli, *args],
                              input=b"Private question", env=env, cwd=folder, capture_output=True, timeout=20)

    project = str(uuid4())
    commands = [
        (handoff / "brief.py", "--project", project),
        (day / "review.py", "--workspace", "--day", "today"),
        (worker / "review.py", "--workspace"),
        (worker / "capacity.py", "--project", project, "--each-mib", "64", "--slots", "1", "--memory-mib", "64"),
    ]

    def snapshot():
        return {p.name: (p.stat().st_mode, p.read_bytes()) for p in database.parent.iterdir()}

    def reject():
        if database.exists():
            database.chmod(0o644)
        before = snapshot()
        for cmd in commands:
            result = invoke(*cmd)
            assert result.returncode and not result.stdout and b"existing Daymark workspace" in result.stderr, cmd
            assert all(x not in result.stderr for x in (str(folder).encode(), b"Private", b"Traceback", project.encode()))
            assert snapshot() == before, cmd
        database.unlink(missing_ok=True)

    reject()
    database.touch()
    reject()
    database.write_bytes(b"Private document" * 32)
    reject()
    with closing(sqlite3.connect(database)) as foreign:
        foreign.execute("CREATE TABLE letters (body TEXT)")
        foreign.execute("INSERT INTO letters VALUES ('Private letter')")
        foreign.commit()
    reject()
    # Reading a closed WAL database in mode=ro alone can leave new sidecars.
    archived = folder / "archived.sqlite"
    with closing(sqlite3.connect(archived)) as foreign:
        assert foreign.execute("PRAGMA journal_mode=WAL").fetchone()[0] == "wal"
        foreign.execute("CREATE TABLE messages (body TEXT)")
        foreign.execute("PRAGMA wal_checkpoint(TRUNCATE)").fetchall()
    shutil.copyfile(archived, database)
    assert database.is_file() and len(snapshot()) == 1
    reject()
    with closing(sqlite3.connect(database)) as lookalike:
        lookalike.execute("CREATE TABLE records (seq INTEGER PRIMARY KEY, kind TEXT, id TEXT, json BLOB)")
        lookalike.execute("CREATE INDEX records_recent ON records(kind,seq DESC)")
    reject()

    def make_table(connection, required="NOT NULL", unique=", UNIQUE(kind,id)", index="kind,seq DESC"):
        connection.execute(f"CREATE TABLE records (seq INTEGER PRIMARY KEY AUTOINCREMENT, "
                           f"kind TEXT {required}, id TEXT {required}, json TEXT {required}{unique})")
        connection.execute(f"CREATE INDEX records_recent ON records({index})")

    for change in (dict(required=""), dict(unique=""), dict(unique=", UNIQUE(id,kind)"),
                   dict(index="id"), dict(index="kind,seq ASC")):
        with closing(sqlite3.connect(database)) as lookalike:
            make_table(lookalike, **change)
        reject()

    # A newly opened app may still have all of its schema in its live WAL.
    with closing(sqlite3.connect(database)) as active:
        active.execute("PRAGMA journal_mode=WAL")
        active.execute("PRAGMA wal_autocheckpoint=0")
        make_table(active)
        with closing(sqlite3.connect(database.as_uri() + "?mode=ro&immutable=1", uri=True)) as main:
            assert not main.execute("PRAGMA table_info(records)").fetchall()
        result = invoke(*commands[1])
        assert result.returncode == 0 and json.loads(result.stdout)["scope"] == "workspace", result.stderr
    for file in database.parent.iterdir():
        file.unlink()

    # Confirm that a correctly initialized database still works. The individual
    # skill tests cover permitted Memory receipts, projects and task scope.
    subprocess.run([cli, "project", "add", "--name", "Private project"], check=True,
                   env=env, cwd=folder, timeout=20, capture_output=True)
    for command in commands[1:3]:
        result = invoke(*command)
        assert result.returncode == 0 and not result.stderr
        assert json.loads(result.stdout)["scope"] == "workspace" and b"Private" not in result.stdout

    # Do not switch files between the first page and the next one.
    spec = importlib.util.spec_from_file_location("guard", worker / "daymark_workspace.py")
    guard = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(guard)
    with patch.dict(os.environ, env, clear=True):
        checked = guard.DaymarkCLI(cli)
        database.rename(folder / "original.sqlite")
        database.write_bytes(b"Another document" * 32)
        with patch("subprocess.run") as launch:
            try:
                checked.run("review", "days", input=b"{}", timeout=20)
            except ValueError as error:
                assert "existing Daymark workspace" in str(error)
            else:
                raise AssertionError("Workspace replacement went unnoticed")
            launch.assert_not_called()


if __name__ == "__main__":
    with TemporaryDirectory(prefix="daymark-skill-workspace-") as scratch:
        check(Path(sys.argv[1]).resolve(), Path(scratch).resolve())
    print("All four local skill commands protected unrelated files and checked workspace identity.")
