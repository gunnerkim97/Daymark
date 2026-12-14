"""Read one active project's open tasks for a capacity estimate.

T1, T2, ... identify this set of jobs only. Daymark durations are the stored
estimates, including defaults. The result describes possible parallel work,
without calendar slots, deadlines, already-spent time or actual resource use.
"""
from graphlib import CycleError, TopologicalSorter
import json
import subprocess
from uuid import UUID


_INCOMPLETE = "The project changed or its task data is incomplete. Refresh and try again."
_LIMIT = "Choose an active project with 1 to 50 open tasks."
_DEPENDENCY = "A prerequisite is missing or outside this project. Check the links or supply an explicit job list."


def _require(valid, message=_INCOMPLETE):
    if not valid:
        raise ValueError(message)


def _identifier(value):
    try:
        return str(UUID(value)).upper()
    except (TypeError, ValueError, AttributeError):
        raise ValueError("Choose a valid project and check its task links.") from None


def _jobs(items, memory, include_titles):
    # The CLI can reorder tasks at midnights and when priorities change.
    # A consistent internal order keeps labels stable while membership stays fixed.
    names = {key: f"T{i}" for i, key in enumerate(sorted(items), 1)}
    result = []
    for key, label in names.items():
        row = items[key]
        minutes = row.get("duration")
        _require(type(minutes) is int and 1 <= minutes <= 1440,
                 "Each open task needs a stored estimate of 1 to 1440 minutes.")
        _require(row.get("stage") != "hold",
                 "This project has work on hold. Use an explicit list of jobs you can schedule.")
        _require(row.get("stage") in ("todo", "doing"))
        prerequisites = row.get("prerequisites", [])
        _require(isinstance(prerequisites, list) and len(prerequisites) <= 64)
        dependencies = [_identifier(value) for value in prerequisites]
        _require(len(set(dependencies)) == len(dependencies) and key not in dependencies)
        # The caller verifies all other links in the project’s completed-task list before returning.
        job = dict(id=label, minutes=minutes, memoryMiB=memory,
                   after=[names[item] for item in sorted(dependencies) if item in names])
        if include_titles:
            title = row.get("title")
            _require(isinstance(title, str) and title.strip())
            job["title"] = title
        result.append(job)
    try:
        TopologicalSorter({job["id"]: job["after"] for job in result}).prepare()
    except CycleError:
        raise ValueError("Resolve circular prerequisites before planning.") from None
    return result


def load_project(cli, project, memory, include_titles=False):
    """Return jobs with one user-supplied memory estimate per task. Titles are untrusted."""
    _require(type(memory) is int and 1 <= memory <= 16_777_216,
             "Supply positive whole MiB per job up to 16,777,216.")
    _require(type(include_titles) is bool, "Choose explicitly whether to include task titles.")
    project = _identifier(project)
    try:
        from daymark_workspace import DaymarkCLI
        binary = DaymarkCLI(cli)

        def read(group, action, **fields):
            proc = binary.run(group, action, input=json.dumps(fields).encode(), timeout=30)
            _require(proc.returncode == 0, "Check the active project, workspace and Daymark CLI.")
            value = json.loads(proc.stdout)
            _require(isinstance(value, dict))
            return value

        def summary():
            # This endpoint distinguishes an unavailable or archived project
            # from a valid but empty one. Request totals without timeline rows.
            answer = read("project", "summary", id=project, limit=1, offset=10_000_000)
            _require(_identifier(answer.get("id")) == project)
            _require(all(type(answer.get(k)) is int and answer[k] >= 0
                         for k in ("total", "completed", "remainingMinutes")))
            _require(isinstance(answer.get("version"), str) and answer["version"])
            return answer["total"] - answer["completed"], answer["completed"], answer["remainingMinutes"], answer["version"]

        first = summary()
        count, completed, duration, _ = first
        _require(1 <= count <= 50, _LIMIT)

        def page(status, total, offset, limit):
            data = read("task", "list", project=project, status=status, offset=offset, limit=limit)
            _require(type(data.get("total")) is int and data["total"] == total)
            rows = data.get("items")
            _require(isinstance(rows, list) and len(rows) == min(total - offset, limit))
            if offset + len(rows) < total:
                _require(type(data.get("nextOffset")) is int and data["nextOffset"] == offset + len(rows))
            else:
                _require("nextOffset" not in data)
            records = {}
            for row in rows:
                _require(isinstance(row, dict) and _identifier(row.get("projectID")) == project)
                key = _identifier(row.get("id"))
                _require(key not in records and row.get("done") is (status == "done"))
                _require(isinstance(row.get("version"), str) and row["version"])
                if status == "done":
                    _require(row.get("stage") == "done")
                records[key] = row
            return records

        items = page("open", count, 0, 50)
        jobs = _jobs(items, memory, include_titles)
        _require(sum(job["minutes"] for job in jobs) == duration)
        unknown = {_identifier(k) for row in items.values() for k in row.get("prerequisites", [])} - items.keys()
        # Do not call task show or path show. Both can reveal more than the requested scope.
        checked = set(items)
        for offset in range(0, completed, 200):
            if not unknown:
                break
            _require(offset <= 10_000_000, "The CLI cannot page through this history. Supply an explicit list.")
            records = page("done", completed, offset, 200)
            _require(checked.isdisjoint(records))
            checked.update(records)
            unknown.difference_update(records)
        _require(not unknown, _DEPENDENCY)
        _require(page("open", count, 0, 50) == items and summary() == first)
        return jobs
    except (OSError, subprocess.SubprocessError, RuntimeError, UnicodeError,
            json.JSONDecodeError, TypeError, OverflowError):
        raise ValueError("Could not read the selected Daymark project. Check the workspace and CLI.") from None
