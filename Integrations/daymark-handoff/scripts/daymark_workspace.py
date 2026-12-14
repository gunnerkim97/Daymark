"""Check the workspace schema before launching the local Daymark CLI.

Each skill travels independently. Tests/CLI/skill_workspace.py checks that
the copies of this guard stay identical.
"""
from contextlib import closing
import os
from pathlib import Path
import sqlite3
import subprocess


_WORKSPACE = "Choose an existing Daymark workspace."


def _require(valid):
    if not valid:
        raise ValueError(_WORKSPACE)


def _identity(path):
    # Even read commands can initialize a database. Inspect the schema alone
    # before launching the CLI. Read-only mode sees an active write-ahead log.
    _require(path.is_absolute() and path.is_file())
    identity = path.stat()
    _require(identity.st_size >= 100)
    with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True, timeout=3)) as db:
        db.execute("PRAGMA trusted_schema = OFF")
        objects = set(db.execute(
            "SELECT type, name FROM sqlite_master WHERE tbl_name='records' "
            "AND name IN ('records', 'records_recent')"))
        _require(objects == {("table", "records"), ("index", "records_recent")})
        columns = [(name, kind, key) for _, name, kind, _, _, key in db.execute("PRAGMA table_info(records)")]
        _require(columns == [("seq", "INTEGER", 1), ("kind", "TEXT", 0),
                             ("id", "TEXT", 0), ("json", "TEXT", 0)])
    return identity


class DaymarkCLI:
    def __init__(self, binary):
        try:
            self.binary = Path(binary).expanduser().resolve()
            if self.binary.name != "daymarkctl" or not self.binary.is_file() or not os.access(self.binary, os.X_OK):
                raise ValueError("Supply --cli with the path to a trusted daymarkctl executable.")
            default = Path.home() / "Library/Application Support/Daymark/Daymark.sqlite"
            self.path = Path(os.environ.get("DAYMARK_DATABASE", str(default)))
            self.identity = _identity(self.path)
        except (OSError, RuntimeError, sqlite3.Error, UnicodeError):
            raise ValueError(_WORKSPACE) from None

    def run(self, group, action, *, input, timeout):
        # Keep the same workspace through pagination and evidence rechecks.
        try:
            current = self.path.stat()
            _require(current.st_size >= 100 and os.path.samestat(self.identity, current))
        except OSError:
            raise ValueError(_WORKSPACE) from None
        return subprocess.run([str(self.binary), group, action, "--json", "-"],
                              input=input, capture_output=True, timeout=timeout,
                              env=dict(os.environ, DAYMARK_DATABASE=str(self.path)))
