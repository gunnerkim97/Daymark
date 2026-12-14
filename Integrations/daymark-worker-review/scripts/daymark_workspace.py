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
    # Even mode=ro can create WAL sidecars for a closed, unrelated file.
    # A live workspace can have its entire schema in an uncheckpointed WAL.
    wal = Path(str(path) + "-wal")
    uri = path.as_uri() + "?mode=ro"
    if wal.is_file() and wal.stat().st_size:
        _require(Path(str(path) + "-shm").is_file())
    else:
        uri += "&immutable=1"
    with closing(sqlite3.connect(uri, uri=True, timeout=3)) as db:
        db.execute("PRAGMA trusted_schema = OFF")
        objects = set(db.execute(
            "SELECT type, name FROM sqlite_master WHERE tbl_name='records' "
            "AND name IN ('records', 'records_recent')"))
        _require(objects == {("table", "records"), ("index", "records_recent")})
        columns = [(name, kind, required, key) for _, name, kind, required, _, key
                   in db.execute("PRAGMA table_info(records)")]
        _require(columns == [("seq", "INTEGER", 0, 1), ("kind", "TEXT", 1, 0),
                             ("id", "TEXT", 1, 0), ("json", "TEXT", 1, 0)])
        indexes = {name: (unique, origin, partial) for _, name, unique, origin, partial
                   in db.execute("PRAGMA index_list(records)")}
        _require(indexes.get("records_recent") == (0, "c", 0))
        _require(indexes.get("sqlite_autoindex_records_1") == (1, "u", 0))
        for index, expected in (("records_recent", [("kind", 0), ("seq", 1)]),
                                ("sqlite_autoindex_records_1", [("kind", 0), ("id", 0)])):
            fields = [(name, descending) for _, _, name, descending, _, key
                      in db.execute(f"PRAGMA index_xinfo({index})") if key]
            _require(fields == expected)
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
