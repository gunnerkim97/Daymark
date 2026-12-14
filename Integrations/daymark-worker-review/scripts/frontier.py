"""Smallest memory allowances that shorten an exact worker schedule."""

from itertools import combinations

from solver import solve


def frontier(jobs, slots):
    """Return the cheapest plan and each strictly faster one, for up to eight jobs.

    With an exact solver, more memory cannot increase the best finish time.
    A plan's peak is the sum of the demands of at most `slots` simultaneous
    jobs. No intermediate allowance can be the first to enable a faster plan.
    """
    if isinstance(jobs, list) and len(jobs) > 8:
        return []

    def plan(budget):
        return dict(slots=slots, memoryMiB=budget, **solve(jobs, slots, budget))

    # This also validates the input. A batch can exceed the solver's legal
    # ceiling in aggregate, even when each individual job fits.
    fastest = plan(16_777_216)
    demands = [job["memoryMiB"] for job in jobs]
    minimum = max(demands)
    levels = sorted({value for size in range(1, min(slots, len(jobs)) + 1)
                     for group in combinations(demands, size)
                     if minimum <= (value := sum(group)) <= fastest["peakMiB"]})
    index = {budget: i for i, budget in enumerate(levels)}
    first = plan(minimum)
    points = [first]

    def changes(i, left, right):
        # Equal endpoint durations rule out every change between them. The
        # right schedule also certifies its duration down to its actual peak.
        if left["duration"] == right["duration"]:
            return
        j = index[right["peakMiB"]]
        if j == i + 1:
            # Resolve ties just as a direct plan at this allowance would.
            points.append(right if right["memoryMiB"] == levels[j] else plan(levels[j]))
            return
        mid = (i + j) // 2
        middle = plan(levels[mid])
        changes(i, left, middle)
        changes(mid, middle, right)

    changes(0, first, fastest)
    return points
