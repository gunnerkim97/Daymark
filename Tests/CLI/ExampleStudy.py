"""Run only from ExampleStudy.swift with its isolated, Apple-indexed corpus."""
import json
import math
import sys

from integration import LEGACY, command, mcp


def arguments(sample):
    return dict(fact=sample["a"], avoid=sample["b"], field="passage", emphasis=sample["mode"],
                separate=True, limit=3)


def check(reply, sample):
    assert reply["approximate"] and reply["field"] == "passage" and reply["emphasis"] == sample["mode"]
    assert [row["id"] for row in reply["items"]] == sample["ids"]
    assert reply["available"] >= 3
    for row, expected in zip(reply["items"], sample["scores"]):
        assert row["separate"] and "quote" not in row and "statement" not in row
        assert math.isclose(row["score"], expected, abs_tol=1e-8)
        weight = {"nearest": 0, "balanced": .5, "distinct": 1}[sample["mode"]]
        assert math.isclose(row["toward"] - weight * row["away"], expected, abs_tol=1e-8)


if __name__ == "__main__":
    calls = json.load(sys.stdin)
    assert len(calls) == 6
    for sample in calls:
        check(command("memory", "similar", "--json", "-", stdin=arguments(sample)), sample)
    for modern in (False, True):
        with mcp("--preset", "memory") as pipe:
            if not modern:
                pipe.ask("initialize", {"protocolVersion": LEGACY, "capabilities": {},
                                        "clientInfo": {"name": "examples", "version": "1"}}, modern=False)
                pipe.send("notifications/initialized", modern=False, rpc_id=None)
            for sample in calls:
                body = {"name": "daymark_memory_similar", "arguments": arguments(sample)}
                result = pipe.ask("tools/call", body, modern=modern)["result"]
                assert not result["isError"], result
                check(result["structuredContent"], sample)
    print("All six comparisons matched Swift on CLI and both MCP versions.")
