"""Check the advisory capacity planner without an app, database or running jobs."""
import copy
import itertools
from functools import lru_cache
from pathlib import Path
import random
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Integrations/daymark-worker-review/scripts"))
from solver import solve


def job(name, minutes, memory, *after):
    return dict(id=name, minutes=minutes, memoryMiB=memory, after=list(after))


def oracle(rows, slots, memory):
    """Independent small-instance check. Try each legal subset at every minute.

    Each job can wait (-1), have a positive number of minutes left or be
    finished (0). An idle minute is useful only while other jobs are active.
    """
    positions = {row["id"]: idx for idx, row in enumerate(rows)}
    parents = [[positions[x] for x in row.get("after", [])] for row in rows]
    demands = [row["memoryMiB"] for row in rows]

    @lru_cache(None)
    def remaining(state):
        if not any(state):
            return 0
        active = [i for i, value in enumerate(state) if value > 0]
        ready = [i for i, value in enumerate(state)
                 if value < 0 and all(state[p] == 0 for p in parents[i])]
        free = memory - sum(demands[i] for i in active)
        answers = []
        for count in range(0 if active else 1, min(slots - len(active), len(ready)) + 1):
            for batch in itertools.combinations(ready, count):
                if sum(demands[i] for i in batch) > free:
                    continue
                next_state = list(state)
                for i in batch:
                    next_state[i] = rows[i]["minutes"]
                answers.append(1 + remaining(tuple(v - 1 if v > 0 else v for v in next_state)))
        return min(answers)

    result = remaining((-1,) * len(rows))
    remaining.cache_clear()
    return result


def checked(rows, slots, memory, **kwargs):
    original = copy.deepcopy(rows)
    result = solve(rows, slots, memory, **kwargs)
    assert rows == original
    schedule = result["schedule"]
    lookup = {x["id"]: x for x in schedule}
    assert len(schedule) == len(lookup) == len(rows)
    assert set(lookup) == {r["id"] for r in rows}
    assert schedule == sorted(schedule, key=lambda x: (x["start"], x["lane"]))
    assert result["duration"] == max(x["end"] for x in schedule)
    assert min(x["start"] for x in schedule) == 0
    assert 0 < result["lowerBound"] <= result["duration"]
    assert result["optimal"] is (result["lowerBound"] == result["duration"])
    demands = {}
    for row in rows:
        item = lookup[row["id"]]
        demands[item["id"]] = row["memoryMiB"]
        assert all(type(item[k]) is int for k in ("start", "end", "lane"))
        assert 1 <= item["lane"] <= slots
        assert item["end"] == item["start"] + row["minutes"]
        assert all(lookup[p]["end"] <= item["start"] for p in row.get("after", []))
    peak = 0
    for minute in {x["start"] for x in schedule}:
        running = [x for x in schedule if x["start"] <= minute < x["end"]]
        assert len(running) == len({x["lane"] for x in running}) <= slots
        peak = max(peak, sum(demands[x["id"]] for x in running))
    assert peak == result["peakMiB"] <= memory
    return result


def reject(rows, slots=2, memory=12, **kwargs):
    try:
        solve(rows, slots, memory, **kwargs)
    except ValueError as e:
        assert str(e).strip()
    else:
        raise AssertionError("Invalid planner input accepted")


def invalid_cases():
    ok = job("a", 1, 1)
    for bad in (None, False, True, 1.0, "1", -1, 0):
        reject([ok], slots=bad)
        reject([ok], memory=bad)
        reject([dict(ok, minutes=bad)])
        reject([dict(ok, memoryMiB=bad)])
    reject([ok], slots=33)
    reject([ok], memory=16_777_217)
    reject([ok], exact=1)
    reject([dict(ok, minutes=525_601)])
    reject([dict(ok, memoryMiB=13)])
    for bad in (None, "", " ", " a", "x ", "x\ny", "a\x00", "a\u202eb", False, 1, [], {}):
        reject([dict(ok, id=bad)])
        reject([dict(ok, after=[bad])])
    for bad in (None, [], {}, [None], [ok, ok], [{"id": "x"}], [job(str(n), 1, 1) for n in range(51)]):
        reject(bad)
    for bad in ("a", None, {}, ["missing"], ["b"], ["a", "a"]):
        reject([ok, dict(ok, id="b", after=bad)])
    reject([ok, job("b", 2, 4, "c"), job("c", 2, 4, "d"), job("d", 2, 4, "b")])


def examples():
    # An 8 GiB load can overlap with 4 GiB but not 6 GiB. The allowance
    # becomes available at the exact minute the earlier job ends.
    rows = [job("모델", 8, 8192), job("Build", 7, 4096), job("Index", 6, 6144)]
    answer = checked(rows, 2, 12 * 1024)
    assert answer["duration"] == 14 and answer["peakMiB"] == 12 * 1024
    assert checked(rows, 1, 12 * 1024)["duration"] == 21
    # Starting both available jobs immediately at t=0 delays c until t=3
    # and finishes at t=9. Waiting to start b leaves enough room for c.
    rows = [job("a", 1, 3), job("b", 3, 4), job("c", 3, 7, "a"), job("d", 3, 3, "c")]
    answer = checked(rows, 2, 10)
    assert answer["duration"] == oracle(rows, 2, 10) == 7
    assert [x["id"] for x in answer["schedule"] if x["start"] == 0] == ["a"]
    rows = [job("0", 4, 10), job("1", 6, 5), job("2", 4, 3), job("3", 3, 11), job("4", 8, 1, "2", "3")]
    assert checked(rows, 4, 12)["duration"] == oracle(rows, 4, 12) == 15
    # Parse a minimal row without the optional predecessor list.
    row = dict(id="One job", minutes=525_600, memoryMiB=16_777_216)
    assert checked([row], 32, 16_777_216)["duration"] == 525_600
    chain = [job(str(i), 525_600, 16_777_216, *([str(i - 1)] if i else [])) for i in range(50)]
    assert checked(chain, 32, 16_777_216)["duration"] == 50 * 525_600
    # Thirteen equal jobs on three lanes need five waves, even though
    # the simple resource lower bounds only prove thirteen minutes.
    waves = [job(str(i), 3, 1) for i in range(13)]
    result = checked(waves, 3, 10)
    assert result["duration"] == 15 and not result["optimal"]
    assert checked(waves[::-1], 3, 10) == result


def randomized():
    rng = random.Random(643970)
    for case in range(240):
        count = 1 + case % 6
        slots, memory = rng.randint(1, 4), rng.randint(3, 9)
        rows = []
        for i in range(count):
            before = [row["id"] for row in rows if rng.random() < 0.24]
            rows.append(job("작업 " + str(count - i), rng.randint(1, 4), rng.randint(1, memory), *before))
        expected = oracle(rows, slots, memory)
        result = checked(rows, slots, memory)
        assert result["optimal"] and result["duration"] == expected, (case, rows, result, expected)
        fast = checked(rows, slots, memory, exact=False)
        assert fast["lowerBound"] <= expected <= fast["duration"], (case, rows, fast, expected)
        rng.shuffle(rows)
        for row in rows:
            rng.shuffle(row["after"])
        assert solve(rows, slots, memory) == result
    for count in (7, 8, 9, 12, 13, 32, 50):
        rows = [job(str(i), rng.randint(1, 120), rng.randint(1, 16)) for i in range(count)]
        answer = checked(rows, 4, 21)
        assert answer == solve(rows[::-1], 4, 21)
        fast = checked(rows, 4, 21, exact=False)
        assert answer["duration"] <= fast["duration"]


if __name__ == "__main__":
    invalid_cases()
    examples()
    randomized()
    print("Capacity plans matched 240 independent optima and passed dependency, memory and lane checks through 50 jobs.")
