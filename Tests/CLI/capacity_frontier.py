"""Check every budget, including allowances between the planner's breakpoints."""
from copy import deepcopy
from itertools import combinations, product
from pathlib import Path
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Integrations/daymark-worker-review/scripts"))
from capacity_solver import job, oracle
from capacity import EXAMPLE, plan
import frontier as planner


def check(rows, slots, expected):
    before = deepcopy(rows)
    points = planner.frontier(rows, slots)
    got = [(p["memoryMiB"], p["duration"]) for p in points]
    assert got == expected, (rows, slots, expected, got)
    assert points == planner.frontier(rows[::-1], slots)
    for point in points:
        budget = point["memoryMiB"]
        assert point["optimal"] and point["duration"] == point["lowerBound"]
        assert point["peakMiB"] == budget
        assert point == plan(rows, slots, budget)
    assert rows == before


def exhaustive():
    # All durations and demands of 1 or 2, every dependency graph in
    # topological order, and every useful worker count through three jobs.
    cases = budgets = 0
    for n in range(1, 4):
        edges = list(combinations(range(n), 2))
        for mask in range(1 << len(edges)):
            parents = [[] for _ in range(n)]
            for k, (a, b) in enumerate(edges):
                if mask & (1 << k):
                    parents[b].append(str(a))
            for values in product((1, 2), repeat=2 * n):
                rows = [job(str(i), values[i], values[i + n], *parents[i]) for i in range(n)]
                demands = values[n:]
                for slots in range(1, n + 1):
                    expected = []
                    for budget in range(max(demands), sum(demands) + 1):
                        # Independent minute-by-minute enumeration, including deliberate waits.
                        best = oracle(rows, slots, budget)
                        budgets += 1
                        if not expected or best < expected[-1][1]:
                            expected.append((budget, best))
                    check(rows, slots, expected)
                    cases += 1
    return cases, budgets


def examples():
    check(EXAMPLE, 1, [(8192, 75)])
    first = [(8192, 67), (9216, 64), (10240, 55), (14336, 41)]
    check(EXAMPLE, 2, first)
    for slots in (3, 32):
        check(EXAMPLE, slots, first + [(17408, 40), (18432, 38)])
    limit = 16_777_216
    check([job("a", 3, limit), job("b", 5, 1)], 2, [(limit, 8)])
    check([job("a", 3, limit - 1), job("b", 5, 1)], 2, [(limit - 1, 8), (limit, 5)])
    # Delay b to run with d. Starting it alongside a postpones c.
    check([job("a", 1, 3), job("b", 3, 4), job("c", 3, 7, "a"), job("d", 3, 3, "c")],
          2, [(7, 7)])
    # Eight independent jobs have 128 distinct candidate budgets at or
    # above the largest demand. A long first job hides seven short jobs.
    rows = [job(str(i), 100 if not i else 1, 2**i) for i in range(8)]
    with patch.object(planner, "solve", wraps=planner.solve) as solve:
        got = planner.frontier(rows, 8)
        assert [(p["memoryMiB"], p["duration"]) for p in got] == [(128, 101), (129, 100)]
        assert solve.call_count < 16
    assert planner.frontier(rows + [job("9", 1, 1)], 8) == []
    for invalid, slots in (([], 1), (rows, 0), (rows, 33), ([job("a", 1, limit + 1)], 1),
                           ([job("a", 1, 1, "b"), job("b", 1, 1, "a")], 1)):
        try:
            planner.frontier(invalid, slots)
        except ValueError:
            continue
        raise AssertionError("Invalid input accepted")


if __name__ == "__main__":
    examples()
    cases, budgets = exhaustive()
    print(f"Exact frontiers matched {cases} independent cases across {budgets} integer budgets.")
