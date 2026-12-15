"""Update the annotated feature captures used by the repository overview."""
import argparse
from pathlib import Path
from annotate import annotate, render

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "docs/images"
FEATURES = {
    "quick-find": (".audit/quick-search-light/search-all.png", "Find an indirect match", [
        ("Start with a name", "Search a title or #tag.", "Use the menu to narrow results.", (56, 21, 454, 30), "right"),
        ("Follow connections", "Press ⌘G to show only linked", "records in the current index.", (22, 59, 141, 29), "left"),
        ("Read the reason", "The lens task appears because", "the field guide depends on it.", (23, 231, 470, 153), "right"),
    ]),
    "arrange-guide": ("docs/images/widget-placement.png", "Arrange dashboard widgets", [
        ("Choose a size", "Hold a title to start editing.", "Choose a size that fits the view.", (134, 69, 96, 31), "right"),
        ("Leave an opening", "Drag onto a dashed cell.", "Auto-fit closes empty spaces.", (594, 342, 280, 128), "left"),
        ("Place a widget", "The outline marks the selection.", "Arrow keys move it on the grid.", (592, 485, 285, 275), "left"),
    ]),
    "review-dispute": ("docs/images/memory-answer-disputed.png", "Review conflicting evidence", [
        ("See the outcome", "Two sources disagree on which", "room to use for a meeting.", (390, 9, 92, 31), "left"),
        ("Compare the originals", "Open the cited lines and check", "who changed the meeting room.", (17, 162, 492, 158), "left"),
        ("Change the question", "Choose other excerpts or ask", "which account came later.", (259, 423, 186, 30), "left"),
    ]),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--recapture", action="store_true", help="Use fresh fixtures from the audit directory")
    options = parser.parse_args()
    for name, (source, title, steps) in FEATURES.items():
        target = OUT / (name + ".svg")
        original = ROOT / source if options.recapture or not target.exists() else target
        if options.check:
            if target.read_text(encoding="utf-8") != render(original, title, steps):
                raise SystemExit(f"Regenerate {target} with scripts/tour/highlights.py")
        else:
            annotate(original, target, title, steps)
    print(f"Checked {len(FEATURES)} annotated features.")


if __name__ == "__main__":
    main()
