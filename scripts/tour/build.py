#!/usr/bin/env python3
"""Bundle Daymark's synthetic native previews into one bilingual offline guide."""
import argparse
from base64 import b64encode
from pathlib import Path
import json
import re
import struct
import subprocess
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]

# Every page appears once. A thematic order keeps near neighbors together.
GROUPS = [
    ("Your day", "하루 관리", "dashboard briefing tasks planner focus review diary habits"),
    ("Plans & projects", "계획과 프로젝트", "projects goals forecast planB returnWindows before days dispatch"),
    ("Notes & evidence", "기록과 근거", "library workspaceMap memory research watchlist listening rehearsal canvas"),
    ("Make & check", "제작과 검토", "writing figures briefReview proofs tables transforms workshop paperReturn"),
    ("People & places", "협업과 현장", "people waits updates desks show"),
    ("Agents & routines", "에이전트와 자동화", "agents questions proposals claims packs drafts trials routines"),
    ("Customize", "환경 설정", "settings"),
]
WALKS = [
    ("Plan a morning", "아침 계획 세우기", "dashboard briefing tasks planner focus"),
    ("Write about the day", "오늘의 일기 쓰기", "review habits diary memory"),
    ("Handle a delay", "일정 변경에 대처하기", "forecast planB returnWindows waits"),
    ("Follow an agent", "에이전트 작업 살펴보기", "agents questions claims proposals trials"),
    ("Trace a decision", "결정의 근거 찾기", "library workspaceMap memory packs updates"),
    ("Check a publication", "출판물 검토하기", "research writing figures briefReview proofs"),
    ("Prepare an event", "행사 준비하기", "people dispatch desks show"),
]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def png(path, expected=None):
    data = path.read_bytes()
    require(data[:8] == b"\x89PNG\r\n\x1a\n" and len(data) > 4096, f"Expected a PNG at {path}")
    if expected:
        size = struct.unpack(">II", data[16:24])
        require(size == expected or size == tuple(x * 2 for x in expected), f"Unexpected size at {path} {size}")
    return "data:image/png;base64," + b64encode(data).decode("ascii")


def catalog():
    registry = (ROOT / "Sources/Daymark/Platform/Modules.swift").read_text()
    names = re.findall(r'case \.(\w+): return \("([^"]+)", "[^"]+", [^,]+, "([^"]+)"\)', registry)
    descriptions = {code: [title, text] for code, title, text in names}
    all_pages = [k for _, _, codes in GROUPS for k in codes.split()]
    require(len(all_pages) == len(set(all_pages)) and set(all_pages) == descriptions.keys(), "Update the module groups")
    for _, _, walk in WALKS:
        require(set(walk.split()) <= set(all_pages), "Unknown page in a guided walk")
    return descriptions


def assemble(folder, output):
    tips = json.loads((HERE / "guide.json").read_text())
    names = catalog()
    require(tips.keys() == names.keys(), "Every module needs a guide entry")
    pages = {}
    for code, (title, summary) in names.items():
        item = tips[code]
        require(item.keys() == {"ko", "summary_ko", "try", "try_ko", "next"} and
                all(isinstance(v, str) and v.strip() for v in item.values()) and
                item["next"] in names and item["next"] != code, f"Invalid guide entry {code}")
        pages[code] = dict(item, title=title, summary=summary,
                           light=png(folder / "light" / (code + ".png"), (1220, 848)),
                           dark=png(folder / "dark" / (code + ".png"), (1220, 848)))
    with TemporaryDirectory(prefix="daymark-tour-") as tmp:
        iconset = Path(tmp) / "Daymark.iconset"
        subprocess.run(["swift", str(ROOT / "scripts/Icon.swift"), str(iconset)], check=True)
        icon = png(iconset / "icon_128x128.png")
    raw = json.dumps(dict(groups=GROUPS, walks=WALKS, pages=pages),
                     ensure_ascii=False, separators=(",", ":")).replace("<", r"\u003c")
    page = (HERE / "tour.html").read_text()
    require(page.count("__DATA__") == 1 and page.count("__ICON__") > 0, "Check the template tokens")
    page = page.replace("__ICON__", icon).replace("__DATA__", raw)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(page)
    print(f"Saved {output.name} with {len(pages)} pages, {len(WALKS)} walks and {len(pages) * 2} native previews.")


def build(folder, output):
    # Native window captures use the current display's ICC profile. Export
    # them in standard sRGB so the file carries no device-specific profile.
    with TemporaryDirectory(prefix="daymark-guide-") as tmp:
        dest = Path(tmp)
        keys = catalog()
        for mode in ("light", "dark"):
            target = dest / mode
            target.mkdir()
            inputs = [str(folder / mode / (key + ".png")) for key in keys]
            subprocess.run(["/usr/bin/sips", "--matchTo", "/System/Library/ColorSync/Profiles/sRGB Profile.icc",
                            *inputs, "--out", str(target)], check=True, stdout=subprocess.DEVNULL)
        assemble(dest, output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path, help="Disposable preview folder created by scripts/tour-capture.sh")
    parser.add_argument("--output", type=Path, default=ROOT / "dist/Daymark-Tour.html")
    args = parser.parse_args()
    build(args.folder, args.output)
