"""Update the annotated feature captures used by the repository overview.

Run scripts/check-quick-search.sh for the Mac search and shortlist previews.
The Meaning image comes from scripts/embeddings/check-live-search.py using
the local model and a disposable workspace. Checks reuse the embedded PNGs.
"""
import argparse
from pathlib import Path
from annotate import annotate, render

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "docs/images"
FEATURES = {
    "task-shortlist": (".audit/quick-search-light/shortlist-compare.png", "Choose between two tasks", [
        ("Set a target", "Choose 2–16 ready tasks and", "how many you want to keep.", (428, 16, 134, 31), "left"),
        ("Compare two cards", "Press 1 or 2 to choose a task.", "Press S to skip the pair.", (17, 81, 544, 163), "left"),
        ("Read the ranks", "The map ranks first or second,", "so its place is secure.", (27, 290, 521, 44), "right"),
    ]),
    "quick-find": (".audit/quick-search-light/search-all.png", "Find an indirect match", [
        ("Search by name", "Type Orchard. Use the menu", "to limit results to one type.", (57, 20, 435, 32), "right"),
        ("Follow connections", "Press ⌘G to see only records", "linked to matches in Memory.", (21, 58, 142, 31), "left"),
        ("Read the reason", "The lens task appears because", "the field guide depends on it.", (23, 231, 470, 153), "right"),
    ]),
    "meaning-search": (".audit/meaning-native/meaning-english.png", "Find a Korean note with an English question", [
        ("Recall a detail", "Ask in English where to leave", "luggage at a train station.", (57, 20, 365, 32), "right"),
        ("Search by meaning", "Press ⌘Y to search approved", "notes with a local model.", (165, 58, 117, 31), "right"),
        ("Check the source", "Press Return to open the note", "and read the Korean passage.", (16, 109, 648, 55), "left"),
    ]),
    "meaning-task": (".audit/meaning-native/meaning-task-korean.png", "Find an English task from a Korean phrase", [
        ("Describe the errand", "The Korean query mentions", "a passport and an ID photo.", (57, 19, 325, 33), "right"),
        ("Search by meaning", "Choose Task and press ⌘Y.", "The model runs on this Mac.", (165, 58, 117, 31), "right"),
        ("Open the task", "The title names the office.", "The notes mention renewal.", (16, 109, 648, 55), "left"),
    ]),
    "graph-first-steps": ("docs/images/memory-practice.png", "Follow the evidence for a framing decision", [
        ("Follow the arrows", "Riverside shows a print.", "That print needs UV glass.", (29, 146, 474, 69), "right"),
        ("Read both notes", "Each arrow comes from a", "different sentence below.", (21, 222, 390, 60), "right"),
        ("Try removing a link", "Uncheck the care note.", "The glass becomes unknown.", (16, 295, 161, 27), "right"),
    ]),
    "agent-comparison": ("docs/images/comparison.png", "Compare two agents on one assignment", [
        ("Check the roles", "Two agents answer the same", "question in different roles.", (32, 197, 411, 79), "left"),
        ("Find a disagreement", "Search both answers for ferry.", "Which image should come first?", (20, 137, 900, 37), "right"),
        ("Keep a passage", "Choose the lines to include in", "a separate synthesis request.", (790, 290, 116, 28), "left"),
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
    parser.add_argument("--only", action="append", choices=FEATURES, help="Limit work to one feature. Repeat to add more.")
    parser.add_argument("--meaning-dir", type=Path, help="Custom output folder of check-live-search.py")
    options = parser.parse_args()
    names = options.only or FEATURES
    for name in names:
        source, title, steps = FEATURES[name]
        if name.startswith("meaning-") and options.meaning_dir:
            source = options.meaning_dir.resolve() / Path(source).name
        target = OUT / (name + ".svg")
        original = ROOT / source if options.recapture or not target.exists() else target
        if options.check:
            if target.read_text(encoding="utf-8") != render(original, title, steps):
                raise SystemExit(f"Regenerate {target} with scripts/tour/highlights.py")
        else:
            annotate(original, target, title, steps)
    print(f"Checked {len(names)} annotated features.")


if __name__ == "__main__":
    main()
