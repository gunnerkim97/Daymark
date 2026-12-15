"""Reproduce the mobile tour from unmodified simulator captures and SVG callouts.

Use --check to verify every caption and highlight from the embedded PNGs.
To replace the workflow pictures, export each disposable preview test result
with `xcrun xcresulttool export attachments --path RESULT --output-path DIR`.
Review both sets of app screenshots, then pass --attachments PHONE_DIR PAD_DIR.
Check the numbered regions after any layout change.
"""
import argparse
import base64
from html import escape
import json
from pathlib import Path
import struct
from textwrap import wrap

from annotate import COLORS, capture

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "docs/images/mobile"
# Only named app captures from the isolated DaymarkUITests preview are eligible.
# Never embed an automatic test failure screenshot or a recording.
ATTACHMENTS = {
    "phone-quick-add-ko": "phone-quick-add",
    "phone-find-time": "phone-find-time",
    "phone-meaning": "phone-meaning",
    "pad-shortlist": "pad-shortlist",
}
# Coordinates use a 780-unit portrait reference height. The embedded image is
# the original full-resolution simulator PNG, also available via capture().
SCREENS = {
    "phone-dashboard": ("Today on iPhone", [
        ("Plan the day", "Tap the date to open Planner. Use the sliders to arrange widgets or the plus to add a task.", (12, 53, 334, 45)),
        ("Finish a task", "Tap the circle to complete it or the title to change the details. The bar reflects today’s tasks.", (12, 202, 335, 171)),
        ("Start a timer", "Start 25 minutes of focus here. Tap the heading to choose a task or a different duration.", (12, 555, 164, 165)),
    ]),
    "phone-search": ("Search through links", [
        ("Choose a scope", "Search across the workspace or limit results to tasks, notes or projects.", (11, 204, 336, 34)),
        ("Open a match", "The note and the task both mention North. Tap the connection count to explore their neighbors.", (11, 291, 336, 154)),
        ("See the reason", "The project title has no matching word. The task inside it connects the project to this search.", (11, 484, 336, 98)),
    ]),
    "phone-meaning": ("Trace a search result", [
        ("Check the model", "Meaning looks for similar passages. Here the English model is unavailable, so Daymark searches text and links.", (11, 245, 336, 115)),
        ("Find the word", "Search for “lens” and open North bank walk. The note reminds you to bring a 35 mm lens.", (11, 395, 336, 79)),
        ("Follow the note", "Walk the north bank appears because the task has that note attached. Tap the task to open it or the count to explore its links.", (11, 520, 336, 79)),
    ]),
    "phone-quick-add": ("Add a task in one line", [
        ("Type in either language", "In Tasks, open Quick add. Write the title, date, start time and estimate in English or Korean.", (11, 146, 336, 48)),
        ("Keep or fix the text", "Tap Keep original text if a date belongs in the title. Open “Wrong keyboard?” to review a correction.", (11, 198, 336, 94)),
        ("Check the draft", "The proof review starts tomorrow at 15:00 and takes 45 minutes. Check the tag, then tap Add task to save.", (11, 336, 336, 164)),
    ]),
    "phone-find-time": ("Find a free half hour", [
        ("Choose a task", "Pick a day and an Inbox task. You can also choose work already planned for that day without a start time.", (11, 146, 336, 138)),
        ("Leave room between tasks", "Set your hours and a gap. Daymark checks the time blocks on this device. Mac calendars are separate.", (11, 308, 336, 98)),
        ("Review an opening", "Tap the 09:00 suggestion. Adjust the start within the free interval, then tap Schedule task to book it.", (11, 477, 336, 80)),
    ]),
    "phone-tasks": ("Work through a list", [
        ("Check the totals", "Choose a filter to see the matching tasks. Combine a title or tag with a project filter.", (11, 147, 336, 68)),
        ("See the details", "An orange flag marks priority. Two steps are still open and the estimate is 40 minutes.", (13, 260, 332, 74)),
        ("Finish a task", "Tap the circle on the left. Choose Done above to find and reopen a completed task.", (27, 351, 25, 34)),
    ]),
    "phone-arrange": ("Arrange your widgets", [
        ("Choose a widget", "Hold a card on Today to enter Arrange. Use Widgets to bring back a hidden card.", (11, 107, 178, 69)),
        ("Move a card", "Hold the card above its controls and drag to a grid position. Drop onto a neighbor to swap.", (11, 533, 165, 169)),
        ("Change the width", "Tap the diagonal arrows for sizes and directional movement. The minus hides the widget.", (194, 652, 143, 46)),
    ]),
    "phone-planner": ("Give work a time", [
        ("Choose a day", "Read the scheduled minutes and the occupied portions of the day before adding more work.", (11, 145, 336, 221)),
        ("Read the schedule", "Start and end times share a column. Tap a task to adjust its time, project or steps.", (11, 409, 336, 170)),
        ("Keep it flexible", "The proof needs fifteen minutes. Leave it unscheduled until a suitable opening appears.", (11, 620, 336, 78)),
    ]),
    "phone-sync": ("Pair your devices", [
        ("Check the state", "The preview starts with sync off. Open the app on both devices and allow local network access.", (11, 162, 336, 152)),
        ("Choose categories", "Each pair exchanges the categories enabled on both sides. Saved diary entries have a separate switch.", (11, 361, 336, 268)),
        ("Create one group", "Copy the private invitation to your other devices. Anyone with a copy can join the group.", (11, 713, 336, 51)),
    ]),
    "pad-shortlist": ("Choose between two", [
        ("Track the shortlist", "Two of the three tasks will make the shortlist. A task is confirmed once it is sure to finish first or second.", (86, 237, 371, 44)),
        ("Compare two tasks", "Check the estimates and dates. Tap the task you would finish first, or press 1 or 2 on a keyboard.", (86, 311, 371, 114)),
        ("Read the ranks", "A rank of 1–3 means the task could still finish anywhere from first to third. Comparing tasks leaves dates and priorities unchanged.", (86, 435, 371, 121)),
    ]),
    "pad-dashboard": ("Today on iPad", [
        ("Keep tools in reach", "Select a page in the sidebar. The search button above the list also works with a hardware keyboard using ⌘K.", (8, 20, 192, 439)),
        ("Adjust the layout", "Hold a card to enter Arrange. Drag to swap widgets or use the size menu to move them one position.", (215, 381, 314, 124)),
        ("Check your group", "Open Sync devices to select categories, pair a device or compare conflicting edits.", (5, 723, 194, 50)),
    ]),
    "pad-map": ("Explore a project", [
        ("Open the record", "The title above the diagram shows the current selection. Open it to inspect the project.", (216, 87, 310, 59)),
        ("Follow a link", "Choose a task around the project to move that task to the center and reveal its other links.", (225, 146, 293, 185)),
        ("Read the relationship", "Each row explains a connection in words. The list also works when larger text replaces the diagram.", (216, 343, 310, 238)),
    ]),
    "phone-dark-habits": ("Check in after work", [
        ("See the week", "Compare goals met today with the last seven days. Rest days are excluded from the total.", (12, 146, 335, 93)),
        ("Read the history", "The highlighted column is today. Select a day to inspect its record or adjust a manual check-in.", (12, 245, 335, 129)),
        ("Record a habit", "Tap plus for another check-in. The pencil opens the habit’s goal and schedule.", (12, 380, 335, 129)),
    ]),
}


def workflow_previews(directories):
    previews = {}
    for directory in directories:
        tests = json.loads((directory / "manifest.json").read_text(encoding="utf-8"))
        for test in tests:
            if "DaymarkUITests" not in test["testIdentifier"]:
                continue
            for item in test["attachments"]:
                # Xcode can append an index and UUID after the chosen name.
                label = Path(item["suggestedHumanReadableName"]).stem.split("_", 1)[0]
                name = ATTACHMENTS.get(label)
                if not name or item["isAssociatedWithFailure"]:
                    continue
                path = (directory / item["exportedFileName"]).resolve()
                if path.parent != directory.resolve() or name in previews:
                    raise ValueError(f"Check the exported preview for {label}")
                previews[name] = path
    missing = set(ATTACHMENTS.values()) - previews.keys()
    if missing:
        raise ValueError(f"Missing workflow previews for {', '.join(sorted(missing))}")
    return previews


def render(name, title, notes, path):
    png = capture(path)
    if not png.startswith(b"\x89PNG\r\n\x1a\n") or len(notes) != len(COLORS):
        raise ValueError(f"Expected an original PNG with three callouts for {name}")
    width, height = struct.unpack(">II", png[16:24])
    if (width, height) != ((1668, 2420) if name.startswith("pad") else (1206, 2622)):
        raise ValueError(f"Review regions for {name} at {width} x {height}")
    w = round(width * 780 / height)
    right = w + 65
    total = right + 395
    desc = " ".join(f"{i}. {label}. {body}" for i, (label, body, _) in enumerate(notes, 1))
    lines = [
        '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"',
        f' width="{total}" height="828" viewBox="0 0 {total} 828" role="img" aria-labelledby="title desc">',
        f'<title id="title">{escape(title)}</title><desc id="desc">{escape(desc)}</desc>',
        f'<rect width="{total}" height="828" fill="#f8f9fc" rx="24"/>',
        f'<rect x="21" y="21" width="{w+6}" height="786" fill="#e0e4ee" rx="9"/>',
        f'<image x="24" y="24" width="{w}" height="780" xlink:href="data:image/png;base64,',
        *wrap(base64.b64encode(png).decode("ascii"), 108), '"/>',
        '<g font-family="Arial,Helvetica,sans-serif">',
        f'<text x="{right}" y="79" fill="#192342" font-weight="bold" font-size="28">{escape(title)}</text>',
    ]
    for i, ((label, body, region), (ink, tint)) in enumerate(zip(notes, COLORS), 1):
        x, y, rw, rh = region
        if min(x, y) < 0 or min(rw, rh) <= 0 or x + rw > w or y + rh > 780:
            raise ValueError("Highlight exceeds image")
        top = 120 + (i - 1) * 220
        badge_x = x + rw + (39 if x + rw >= w - 25 else 23)
        badge_y = y + 24 + round(rh / 2)
        lines.extend([
            f'<g id="step{i}">',
            f'<rect x="{x+24}" y="{y+24}" width="{rw}" height="{rh}" rx="12" stroke="white" stroke-width="5" fill="none"/>',
            f'<rect x="{x+24}" y="{y+24}" width="{rw}" height="{rh}" rx="12" stroke="{ink}" stroke-width="2.6" fill="none"/>',
            f'<rect x="{right}" y="{top}" width="370" height="196" rx="15" fill="{tint}"/>',
            f'<text x="{right+62}" y="{top+42}" fill="{ink}" font-size="20" font-weight="bold">{escape(label)}</text>',
        ])
        for cx, cy in [(badge_x, badge_y), (right + 31, top + 35)]:
            lines.extend([f'<circle cx="{cx}" cy="{cy}" r="16" stroke="white" stroke-width="2" fill="{ink}"/>',
                          f'<text x="{cx}" y="{cy+6}" font-size="18" font-weight="bold" text-anchor="middle" fill="white">{i}</text>'])
        words = wrap(body, 36)
        if len(words) > 5:
            raise ValueError("Caption is too long")
        for row, line in enumerate(words):
            lines.append(f'<text x="{right+20}" y="{top+76+row*24}" fill="#273451" font-size="17">{escape(line)}</text>')
        lines.append("</g>")
    return "\n".join(lines + ["</g>", "</svg>", ""])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--recapture", action="store_true", help="Use .audit/mobile/ screenshots")
    parser.add_argument("--attachments", type=Path, nargs="+", metavar="DIR",
                        help="Use reviewed iPhone and iPad preview attachment exports")
    args = parser.parse_args()
    previews = workflow_previews(args.attachments) if args.attachments else {}
    OUT.mkdir(parents=True, exist_ok=True)
    for name, (title, notes) in SCREENS.items():
        dest = OUT / (name + ".svg")
        source = previews.get(name, dest)
        if name not in ATTACHMENTS.values() and (args.recapture or not dest.exists()):
            source = ROOT / f".audit/mobile/{name}.png"
        result = render(name, title, notes, source)
        if args.check:
            if result != dest.read_text(encoding="utf-8"):
                raise SystemExit(f"Update {name} with scripts/tour/mobile.py")
        elif not dest.exists() or dest.read_text(encoding="utf-8") != result:
            dest.write_text(result, encoding="utf-8")
    print(f"Checked {len(SCREENS)} mobile screenshots.")
