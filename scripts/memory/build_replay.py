#!/usr/bin/env python3
"""Build a bilingual, offline page from the saved synthetic radio rankings."""
import argparse
import json
from pathlib import Path

from replay_data import dataset

HERE = Path(__file__).resolve().parent


def build(output):
    data = dataset()
    guide = json.loads((HERE / "replay-guide.json").read_text(encoding="utf-8"))
    if set(guide) != {case["id"] for case in data["cases"]} or len(guide) != 20:
        raise ValueError("The radio guide needs one entry per case.")
    for case in data["cases"]:
        tips = guide[case["id"]]
        if set(tips) != {"title", "ask", "missing"} or not all(
                isinstance(text, list) and len(text) == 2 and all(isinstance(v, str) and v.strip() for v in text)
                for text in tips.values()):
            raise ValueError("Every title and explanation needs both languages.")
        case["guide"] = tips
    page = (HERE / "replay.html").read_text(encoding="utf-8")
    if page.count("__RANKINGS__") != 1:
        raise ValueError("Check the radio template.")
    raw = json.dumps(data, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
    raw = raw.replace("&", r"\u0026").replace("<", r"\u003c").replace(">", r"\u003e")
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("x", encoding="utf-8") as stream:
        stream.write(page.replace("__RANKINGS__", raw))
    print(f"Saved {output.name} with 20 paired examples, 34 notes and 160 recorded retrievals.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="New HTML file")
    build(parser.parse_args().output)
