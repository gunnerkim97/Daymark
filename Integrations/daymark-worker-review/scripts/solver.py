"""Advisory plans for jobs sharing worker slots and an estimated MiB budget.

A job runs continuously from start (inclusive) to end (exclusive). Every
prerequisite must have ended by its start. This module reads no system
state and never starts, stops or reserves a job.
"""
from typing import NamedTuple


class _Job(NamedTuple):
    name: str
    minutes: int
    memory: int
    parents: tuple


def _valid_id(value):
    return isinstance(value, str) and value and value == value.strip() and value.isprintable()


def _validate(rows, slots, memory):
    if type(slots) is not int or not 1 <= slots <= 32:
        raise ValueError("Choose a whole number of worker slots from 1 to 32.")
    if type(memory) is not int or not 1 <= memory <= 16_777_216:
        raise ValueError("Supply a whole memory allowance from 1 to 16,777,216 MiB.")
    if not isinstance(rows, list) or not 1 <= len(rows) <= 50:
        raise ValueError("Supply a list of 1 to 50 jobs.")
    if any(not isinstance(row, dict) or not _valid_id(row.get("id")) for row in rows):
        raise ValueError("Use nonempty printable job IDs without surrounding whitespace.")
    ordered = sorted(rows, key=lambda row: row["id"])
    index = {row["id"]: i for i, row in enumerate(ordered)}
    if len(index) != len(rows):
        raise ValueError("Each job ID must be unique.")
    jobs = []
    for row in ordered:
        minutes = row.get("minutes")
        demand = row.get("memoryMiB")
        if type(minutes) is not int or not 1 <= minutes <= 525_600:
            raise ValueError("Each job needs a whole duration from 1 to 525,600 minutes.")
        if type(demand) is not int or not 1 <= demand <= 16_777_216:
            raise ValueError("Each job needs a whole memoryMiB value from 1 to 16,777,216.")
        if demand > memory:
            raise ValueError("A job exceeds the entire memory allowance. Check individual estimates.")
        after = row.get("after", [])
        if not isinstance(after, list) or not all(_valid_id(key) for key in after):
            raise ValueError("Supply after as a list of job IDs.")
        if len(after) != len(set(after)):
            raise ValueError("List each prerequisite only once per job.")
        if any(key not in index for key in after):
            raise ValueError("A prerequisite refers to an unknown job.")
        jobs.append(_Job(row["id"], minutes, demand, tuple(sorted(index[key] for key in after))))
    return jobs


def _order(jobs, priorities):
    """Stable topological ordering. Lower priority numbers go first."""
    waiting = sorted(range(len(jobs)), key=priorities.__getitem__)
    placed = set()
    order = []
    while waiting:
        for i in waiting:
            if placed.issuperset(jobs[i].parents):
                break
        else:
            raise ValueError("The job prerequisites contain a cycle.")
        waiting.remove(i)
        placed.add(i)
        order.append(i)
    return order


def _lower_bound(jobs, slots, memory, tail):
    # A chain cannot overlap itself. Each slot-minute and each MiB-minute
    # must also fit somewhere in the available capacity.
    def ceil(a, b):
        return (a + b - 1) // b

    bound = max(max(job.minutes + tail[i] for i, job in enumerate(jobs)),
                ceil(sum(job.minutes for job in jobs), slots),
                ceil(sum(job.minutes * job.memory for job in jobs), memory))
    for threshold in {job.memory for job in jobs}:
        # Only floor(memory / threshold) jobs of this size or larger can co-exist.
        work = sum(job.minutes for job in jobs if job.memory >= threshold)
        bound = max(bound, ceil(work, memory // threshold))
    for job in jobs:
        if 2 * job.memory <= memory:
            # Jobs too large to run beside this small job are also too large
            # to run beside each other. Their durations must all be disjoint.
            blocked = sum(x.minutes for x in jobs if job.memory + x.memory > memory)
            bound = max(bound, job.minutes + blocked)
    return bound


def _profile(jobs, ends):
    """Chronological intervals of constant resource use. Zero end means unplaced."""
    events = []
    for job, end in zip(jobs, ends):
        if end:
            events.append((end - job.minutes, 1, job.memory))
            events.append((end, -1, -job.memory))
    count = used = previous = 0
    spans = []
    for time, step, delta in sorted(events):
        if time > previous:
            spans.append((previous, time, count, used))
        previous = time
        count += step
        used += delta
    return spans


def _earliest(job, ends, profile, slots, memory):
    """Place a job in the first gap that stays feasible for its entire run."""
    start = max((ends[p] for p in job.parents), default=0)
    for left, right, count, used in profile:
        if left >= start + job.minutes:
            break
        if right > start and (count == slots or used + job.memory > memory):
            start = right
    return start + job.minutes


def _search(jobs, slots, memory, best, bound, order, tail):
    """Branch on priority, allowing a later choice to fill an earlier gap.

    Consider an optimal schedule ordered by start. Placing jobs in that order
    at their earliest feasible times can only move them left. At and after the
    next original start, every previously placed job has already started and
    finishes no later than it originally did. Thus this search includes an
    optimum, including cases where a worker must deliberately wait.
    """
    seen = set()

    class BudgetReached(Exception):
        pass

    def visit(ends):
        nonlocal best
        if best[0] == bound or ends in seen:
            return
        # A count limit gives the same answer at different machine speeds.
        if len(jobs) > 8 and len(seen) >= 16_000:
            raise BudgetReached
        seen.add(ends)
        profile = _profile(jobs, ends)
        earliest = list(ends)
        choices = []
        for i in order:
            if not ends[i]:
                job = jobs[i]
                end = _earliest(job, earliest, profile, slots, memory)
                # This optimistic finish ignores competition from all the
                # other unplaced jobs. Adding their load cannot improve it.
                if end + tail[i] >= best[0]:
                    return
                earliest[i] = end
                if all(ends[p] for p in job.parents):
                    choices.append((i, end))
        if not choices:
            best = min(best, (max(ends), ends))
        for i, end in choices:
            if best[0] == bound or end + tail[i] >= best[0]:
                continue
            visit(ends[:i] + (end,) + ends[i + 1:])

    try:
        visit((0,) * len(jobs))
        return best, best[0]
    except BudgetReached:
        return best, bound


def solve(jobs, slots, memory, *, exact=True):
    """Return a feasible plan in minutes using one-based worker lanes.

    Input jobs have id, minutes, memoryMiB and optional after (prerequisite
    IDs). The memory argument is also in MiB. Search is exhaustive through
    eight jobs, bounded for nine to twelve, and skipped above twelve or with
    exact=False. A plan is certified only if duration equals lowerBound.
    """
    if type(exact) is not bool:
        raise ValueError("Choose true or false for exact search.")
    jobs = _validate(jobs, slots, memory)
    n = len(jobs)
    initial = _order(jobs, list(range(n)))
    tail = [0] * n
    for i in reversed(initial):
        for p in jobs[i].parents:
            tail[p] = max(tail[p], jobs[i].minutes + tail[i])
    lower = _lower_bound(jobs, slots, memory, tail)
    critical = [-job.minutes - tail[i] for i, job in enumerate(jobs)]
    orders = [_order(jobs, critical), initial]
    for priority in ([-x for x in tail], [-j.minutes for j in jobs], [-j.memory for j in jobs],
                     [-j.minutes * j.memory for j in jobs], [j.minutes for j in jobs],
                     [j.memory for j in jobs]):
        orders.append(_order(jobs, list(zip(priority, critical))))

    def pack(sequence, rows):
        ends = [0] * n
        for i in sequence:
            ends[i] = _earliest(rows[i], ends, _profile(rows, ends), slots, memory)
        return max(ends), tuple(ends)

    # Also build from the finish, then pack the resulting order forward.
    # A job that looked urgent at the start may fit into a better gap later.
    children = [[] for _ in jobs]
    for i, job in enumerate(jobs):
        for parent in job.parents:
            children[parent].append(i)
    reverse = [job._replace(parents=tuple(children[i])) for i, job in enumerate(jobs)]
    best = None
    for order in orders:
        forward = pack(order, jobs)
        best = min(best, forward) if best else forward
        if best[0] == lower:
            break
        _, latest = pack(reversed(order), reverse)
        shifted = sorted(order, key=latest.__getitem__, reverse=True)
        best = min(best, pack(shifted, jobs))
        if best[0] == lower:
            break
    if exact and n <= 12 and best[0] > lower:
        best, lower = _search(jobs, slots, memory, best, lower, orders[0], tail)

    duration, ends = best
    available = [0] * min(slots, n)
    schedule = []
    for start, i in sorted((ends[i] - jobs[i].minutes, i) for i in range(n)):
        lane = next(j for j, until in enumerate(available) if until <= start)
        available[lane] = ends[i]
        schedule.append(dict(id=jobs[i].name, start=start, end=ends[i], lane=lane + 1))
    return dict(duration=duration, lowerBound=lower, optimal=duration == lower,
                peakMiB=max(used for _, _, _, used in _profile(jobs, ends)),
                schedule=schedule)
