"""Rebuild the GitHub visual tour from its embedded native previews.

Run python3 -B scripts/tour/visual.py --check to check the published set.
Pass --previews DIR for reviewed 1220 × 848 captures from tour-capture.sh.
When refreshing, verify the changed screenshots and adjust targets before
committing. Each entry uses the original preview image's pixel coordinates.
"""
import argparse
from pathlib import Path
import re
import struct

from annotate import capture, render

ROOT = Path(__file__).resolve().parents[2]
FIGURES = ROOT / "docs" / "images" / "visual-tour"


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--previews", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    registry = (ROOT / "Sources/Daymark/Platform/Modules.swift").read_text(encoding="utf-8")
    names = re.findall(r'case \.(\w+): return \("([^"]+)"', registry)
    if not names or set(SCREENS) != {key for key, _ in names}:
        raise ValueError("Update annotations for the current module registry")
    for key, name in names:
        mode, *steps = SCREENS[key]
        output = FIGURES / (key + ".svg")
        source = args.previews / mode / (key + ".png") if args.previews else output
        if struct.unpack(">II", capture(source)[16:24]) != (1220, 848):
            raise ValueError(f"Unexpected capture dimensions for {name}")
        svg = render(source, name, steps)
        if args.check:
            if output.read_text(encoding="utf-8") != svg:
                raise ValueError(f"Stale illustration for {name}")
        else:
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text(svg, encoding="utf-8")
    print(f"{len(names)} illustrated screens")


def half(mode, *steps):
    """Use coordinates measured in a 610 × 424 half-size reference."""
    return (mode, *((a, b, c, tuple(2 * n for n in rect), side) for a, b, c, rect, side in steps))


SCREENS = {
    "tasks": ("light",
        ("Read a task", "Field journal is the project.", "One of three steps is done.", (280, 222, 230, 52), "right"),
        ("Check the date", "The proof takes 15 minutes. It", "has a date but no start time.", (1035, 412, 116, 50), "left"),
        ("Find an opening", "What fits? compares open tasks", "with the time you have left.", (777, 19, 115, 44), "left")),
    "planner": ("dark",
        ("Check the day", "The booked total and open time", "reflect the selected day.", (39, 232, 834, 34), "left"),
        ("Read a block", "The 50-minute interview edit runs", "from 10:10 to 11:00.", (85, 379, 778, 58), "bottom"),
        ("Schedule the proof", "Drag the task onto the timeline", "or click to set its start time.", (909, 241, 263, 54), "left")),
    "agents": ("light",
        ("Answer a question", "The reviewer needs a name", "checked before it can continue.", (245, 222, 908, 75), "left"),
        ("Follow a run", "A second worker is comparing", "the interview with field notes.", (245, 309, 908, 74), "left"),
        ("Inspect a result", "Open a completed run to review", "its reply and choose what to save.", (245, 464, 908, 74), "left")),
    "dashboard": half("light",
        ("Plan today", "The Today card shows one of five", "tasks done and 2h 30m left.", (119, 50, 314, 135), "left"),
        ("Start a timer", "Choose a duration. Start runs a", "Focus session from the card.", (119, 193, 153, 135), "left"),
        ("Save a layout", "Open Layouts to keep this set of", "widgets or switch to another.", (381, 16, 47, 20), "top")),
    "settings": half("light",
        ("Find a module", "Search by name or filter the list", "to show only disabled modules.", (116, 62, 239, 22), "right"),
        ("Toggle a module", "This switch hides the module.", "Its saved records stay on disk.", (235, 108, 33, 19), "left"),
        ("Choose the widget", "Clear Dashboard to hide only", "the card. Tasks stays available.", (123, 195, 64, 16), "right")),
    "focus": half("dark",
        ("Pick a task", "Connect the timer to a task", "or keep it as open focus.", (36, 56, 80, 21), "right"),
        ("Set the length", "Choose a preset or enter a", "custom number of minutes.", (417, 55, 137, 22), "left"),
        ("Review the log", "Finished sessions show when", "you started and how long you ran.", (40, 263, 530, 41), "left")),
    "briefing": half("light",
        ("Choose priorities", "Choose up to three open tasks.", "Their scheduled times stay put.", (119, 64, 238, 62), "left"),
        ("Triage a request", "An agent needs a spelling check.", "The tick clears this alert only.", (366, 64, 229, 79), "right"),
        ("Check capacity", "The plan has 2h 30m of work.", "What fits? finds a free interval.", (366, 151, 229, 194), "left")),
    "review": half("light",
        ("Compare weeks", "Select the metric to change", "the seven daily bars.", (122, 70, 163, 84), "left"),
        ("Inspect a project", "Field journal has ten finished", "tasks and two still open.", (123, 215, 467, 20), "left"),
        ("Carry work forward", "Choose unfinished work to move", "into the next plan.", (438, 167, 79, 20), "left")),
    "projects": half("light",
        ("Read the timeline", "Each row shows planned time,", "milestones and deadlines.", (119, 64, 476, 169), "left"),
        ("Check a milestone", "Proof ready links to a task. Each", "has its own completion state.", (124, 264, 464, 29), "left"),
        ("Spot risk", "Use At risk to find tasks that", "could miss a deadline.", (176, 243, 54, 21), "top")),
    "forecast": half("light",
        ("Read the week", "The week has 53 open hours.", "Select a bar to inspect a day.", (119, 65, 272, 200), "left"),
        ("Find a long gap", "Tuesday has 5h 40m free. The", "longest gap is 14:15 to 17:00.", (408, 113, 178, 57), "left"),
        ("Test a commitment", "Try a task shows whether", "it fits before its deadline.", (524, 69, 55, 21), "right")),
    "habits": half("light",
        ("Choose a habit", "Three of six goals are met today.", "Select a habit to see its history.", (119, 65, 142, 35), "left"),
        ("Record progress", "Set the minutes you practiced.", "This entry meets the daily target.", (276, 113, 314, 49), "left"),
        ("Look for patterns", "Choose a day in the 13-week grid", "to inspect that check-in.", (271, 175, 324, 151), "bottom")),
    "goals": half("dark",
        ("Define success", "A finished journal goes to each", "person who was interviewed.", (173, 82, 422, 96), "top"),
        ("Compare pace", "The solid line tracks progress.", "The dotted line shows even pace.", (173, 185, 422, 102), "left"),
        ("Check the measures", "Ready pages, writing days and", "proofs each contribute.", (174, 293, 420, 126), "left")),
    "diary": half("light",
        ("Recall the day", "Finished work, plans and past", "entries appear in separate lists.", (419, 103, 178, 314), "right"),
        ("Find a starting point", "Select moments for local prompts", "or review an optional model request.", (506, 38, 92, 21), "left"),
        ("Keep your words", "Add a prompt to the draft. Save", "your entry when it feels ready.", (126, 352, 279, 39), "top")),
    "people": half("light",
        ("See who is due", "The week includes overdue and", "upcoming check-ins.", (119, 65, 145, 80), "left"),
        ("Prepare to meet", "Review the last conversation and", "prepare an agenda for Mina.", (274, 65, 321, 109), "right"),
        ("Check promises", "One proof is late. Create a task", "to track the next step.", (274, 203, 321, 33), "right")),
    "library": half("light",
        ("Pick a note", "Open the Field journal outline", "to read its linked references.", (121, 168, 144, 45), "left"),
        ("Follow a link", "Select Interview highlights to", "check the words behind the draft.", (280, 125, 302, 31), "right"),
        ("Explore connections", "Follow a related note or create", "a new linked note from this one.", (278, 203, 311, 93), "bottom")),
    "research": half("light",
        ("Ask a question", "This question is linked to the", "task about the opening spread.", (275, 70, 200, 35), "right"),
        ("Check the sources", "One of three sources is read.", "Open a source to save a quote.", (275, 128, 315, 108), "right"),
        ("Write an answer", "Use your highlights as citations", "in a new Library note.", (275, 105, 70, 17), "left")),
    "rehearsal": half("light",
        ("Choose a session", "Five cards are due. Set a batch", "size and start studying.", (120, 68, 111, 75), "right"),
        ("Review the week", "Daily bars predict the number", "of cards coming due.", (290, 69, 298, 72), "left"),
        ("Recheck a source", "Review this card against the", "linked passage before practice.", (124, 349, 464, 31), "left")),
    "workspaceMap": half("light",
        ("Start from a task", "The selected task has four links.", "Use Edit task to open the record.", (292, 188, 130, 58), "top"),
        ("Follow a question", "This link leads to research on", "the opening of the essay.", (450, 145, 135, 40), "top"),
        ("Look further", "Interview highlights is two links", "away via Field journal outline.", (119, 373, 154, 43), "left")),
    "memory": half("dark",
        ("Read the graph", "117 relationships connect", "73 entities across 45 sources.", (15, 112, 580, 47), "left"),
        ("Follow the evidence", "Open the atlas. Pick a link to", "read its claim and citation.", (530, 81, 65, 25), "right"),
        ("Compare accounts", "One conflict needs attention.", "Check each source and date.", (420, 231, 171, 24), "right")),
    "watchlist": half("light",
        ("Choose a source", "Save a copy of a Library note", "or a selected file for comparison.", (530, 37, 68, 23), "right"),
        ("Inspect versions", "The print brief has two versions", "and three pending items.", (124, 124, 464, 29), "left"),
        ("Review changes", "Open the six pending items to", "see which passages changed.", (280, 64, 155, 33), "top")),
    "writing": half("light",
        ("Choose a section", "Before the bells is the second", "section in this outline.", (123, 116, 91, 32), "left"),
        ("Cite a passage", "Choose Cite or Quote under", "the source you want to use.", (483, 167, 108, 71), "right"),
        ("Compile a draft", "Review the sections and export", "Markdown with a bibliography.", (543, 38, 55, 21), "right")),
    "workshop": half("light",
        ("Start from a template", "Meeting follow-up turns action", "items into linked tasks.", (119, 225, 155, 91), "left"),
        ("Inspect a recipe", "This recipe routes open actions", "from the latest notes.", (123, 67, 150, 31), "right"),
        ("Preview the work", "Review each proposed task", "before creating anything.", (511, 73, 44, 21), "top")),
    "briefReview": half("light",
        ("Open a brief", "Start with a deliverable and the", "requirements it needs to meet.", (123, 134, 130, 19), "right"),
        ("Check the evidence", "Two requirements have links.", "One of those has been checked.", (479, 114, 73, 41), "left"),
        ("See what is missing", "Eleven requirements across the", "three briefs still need a passage.", (440, 64, 155, 25), "right")),
    "proofs": half("light",
        ("Select an issue", "The departure date was clipped.", "Check the revised version.", (119, 78, 133, 39), "left"),
        ("Locate it on screen", "Pin 1 marks the date on the", "current version of the ticket.", (302, 172, 97, 36), "left"),
        ("Compare revisions", "The full month now fits. Check", "the change before closing the task.", (266, 322, 323, 69), "left")),
    "tables": half("light",
        ("Define the measure", "Group by Story, average Score", "and keep the print edition.", (119, 82, 476, 45), "left"),
        ("Choose a group", "The river path has a mean of", "8.25 across four responses.", (122, 228, 470, 17), "left"),
        ("Read the rows", "Open a record number to check", "the response behind the score.", (119, 329, 476, 88), "right")),
    "figures": half("light",
        ("Compare two copies", "Paste Korean and English text", "or try the print order example.", (516, 38, 82, 21), "right"),
        ("Reopen a review", "Select the river exhibition to", "inspect saved figure pairs.", (123, 102, 124, 17), "right"),
        ("Spot differences", "One figure is unpaired and", "one pair has different amounts.", (471, 83, 85, 36), "top")),
    "routines": half("light",
        ("Check the schedule", "Morning plan runs on weekdays.", "Evening review is daily.", (123, 85, 119, 104), "right"),
        ("Try one run", "Use the play button to run the", "morning plan manually.", (555, 89, 18, 19), "top"),
        ("Inspect past runs", "Open History to see the outcome", "of earlier runs.", (158, 39, 48, 19), "top")),
    "canvas": half("dark",
        ("Start with a project", "The Riverside photo essay is at", "the center of this board.", (252, 206, 106, 62), "bottom"),
        ("Add context", "A research question connects", "the ferry crossing to the project.", (85, 263, 104, 60), "left"),
        ("Try an idea", "Use a sticky note to suggest", "a different opening photograph.", (421, 263, 104, 60), "right")),
    "proposals": half("light",
        ("Choose a proposal", "The Gemini CLI proposal affects", "two tasks and one note.", (119, 65, 137, 49), "left"),
        ("Compare the edit", "The review moves to 09:30 and", "grows from 30 to 45 minutes.", (267, 172, 317, 59), "right"),
        ("Review the group", "Select changes, check their", "dependencies, then decide.", (519, 401, 79, 20), "left")),
    "desks": half("light",
        ("Choose a desk", "Harbour research opens a project", "with a saved widget layout.", (123, 69, 203, 69), "left"),
        ("Check the resources", "The Interviews desk includes a", "folder, a document and a website.", (366, 135, 146, 23), "right"),
        ("Review before opening", "Choose which resources to open", "on this visit.", (519, 161, 71, 21), "right")),
    "show": half("dark",
        ("Watch the clock", "The current interview is seven", "minutes over time.", (419, 87, 72, 42), "left"),
        ("Find the impact", "The film has a fixed 19:30 start.", "It would now begin at 19:37.", (23, 365, 562, 28), "left"),
        ("Consider cuts", "Preview ways to recover time", "before advancing the show.", (515, 170, 74, 21), "right")),
    "questions": half("light",
        ("Read the queue", "Three questions have five", "workers waiting for an answer.", (119, 64, 317, 33), "left"),
        ("Check the decision", "The finished page size is a", "choice shared by three workers.", (124, 111, 217, 63), "right"),
        ("Choose recipients", "Review which workers will get", "your reply before sending.", (502, 179, 88, 21), "right")),
    "drafts": half("light",
        ("Protect details", "Select names, dates and prices", "before sharing a rewrite request.", (125, 106, 283, 114), "left"),
        ("Review replacements", "The numbered list connects each", "marker with its original detail.", (427, 108, 162, 113), "right"),
        ("Preview the message", "Check the masked text for other", "identifying details before sending.", (518, 400, 80, 20), "left")),
    "listening": half("dark",
        ("Locate a passage", "Select a point in the recording", "or use the playback controls.", (15, 82, 580, 92), "left"),
        ("Check the transcript", "Search captions and return to", "the matching audio.", (16, 181, 336, 235), "left"),
        ("Revisit a clip", "The night shift covers 00:27 to", "00:36. Replay it before quoting.", (367, 237, 219, 29), "right")),
    "transforms": half("light",
        ("Give one example", "Two rules can reproduce the", "sample label Hana / 007.", (119, 64, 476, 29), "left"),
        ("Resolve ambiguity", "On this row the ticket number", "and pickup number differ.", (124, 124, 216, 35), "right"),
        ("Choose the output", "Pick Name with Ticket for 014", "or Name with Pickup for 028.", (124, 166, 466, 65), "left")),
    "packs": half("light",
        ("Pick a reading pack", "Four excerpts are available for", "the first crossing.", (123, 83, 225, 46), "left"),
        ("Inspect the reader", "Preview the selected excerpts", "available to an MCP client.", (124, 133, 57, 19), "left"),
        ("Check citations", "Open a saved reply and compare", "its references with the originals.", (303, 133, 46, 19), "left")),
    "claims": half("light",
        ("Choose a repository", "Review claims in Lighthouse", "or narrow the repository list.", (115, 38, 88, 21), "right"),
        ("See who is blocked", "Oak requested two files for", "a keyboard navigation change.", (124, 146, 458, 29), "left"),
        ("Resolve overlap", "Atlas and Wren hold the files.", "Review a handoff or edit the plan.", (356, 197, 226, 94), "right")),
    "dispatch": half("light",
        ("Read the itinerary", "Leave at 09:21 and return at", "11:17 with 37 minutes to spare.", (122, 91, 469, 65), "left"),
        ("Compare routes", "An earlier return is possible", "by visiting one fewer stop.", (121, 161, 471, 33), "right"),
        ("Review each stop", "Review travel and waiting time", "before booking the trip.", (119, 204, 476, 135), "left")),
    "updates": half("light",
        ("Review the queue", "Three updates are due and two", "replies are still pending.", (119, 65, 317, 40), "left"),
        ("Open a decision", "Saturday cleanup is on version", "three. Two contacts need it.", (119, 165, 476, 32), "right"),
        ("Track recipients", "Add the people who need to know.", "This view sends no messages.", (534, 133, 54, 21), "right")),
    "paperReturn": half("light",
        ("Print a checklist", "Make a page for the tasks you", "want to check off on paper.", (115, 38, 62, 21), "right"),
        ("Identify a page", "Each printed page has a code.", "Drop a scan to match it.", (427, 108, 51, 132), "left"),
        ("Verify each mark", "Two of five tasks from Monday", "have confirmed check marks.", (482, 155, 107, 28), "right")),
    "before": half("light",
        ("Create a check", "Add a reminder for a particular", "project or tag.", (534, 38, 64, 21), "left"),
        ("Prepare to work", "Three tasks need attention", "today. Five have pending checks.", (119, 65, 317, 40), "left"),
        ("Review by destination", "The book jacket task has two", "Focus checks and one agent check.", (471, 109, 118, 50), "left")),
    "days": half("light",
        ("Match days off", "Read across both schedules to", "find a possible shared break.", (120, 81, 474, 104), "left"),
        ("Check the tradeoff", "January 16–19 uses two leave", "days across both people.", (119, 272, 474, 21), "left"),
        ("Review the work", "Check the gallery estimate and", "other work that would move.", (516, 196, 58, 22), "left")),
    "trials": half("dark",
        ("Bring a pair", "Supply two replies per case", "and set the scoring criteria.", (470, 56, 128, 21), "left"),
        ("Grade without names", "Review the answers while the", "identity of each model is hidden.", (15, 80, 580, 32), "left"),
        ("Inspect results", "Reveal the comparison and", "look for cases that got worse.", (15, 152, 580, 32), "left")),
    "planB": half("light",
        ("Choose a safe start", "Artwork fits at 09:00 in both", "versions of the morning.", (123, 129, 466, 22), "left"),
        ("Compare timelines", "If the call starts later, the", "caption work moves before it.", (126, 213, 463, 47), "left"),
        ("Reserve one task", "Commit only the first task while", "the time of the call is uncertain.", (497, 270, 94, 24), "right")),
    "returnWindows": half("light",
        ("Pair two visits", "Reserve setup and follow-up", "around an unattended job.", (540, 38, 58, 21), "left"),
        ("Read the interval", "The render starts at 09:15.", "Return at 11:15 to check it.", (119, 76, 476, 47), "left"),
        ("Check the limit", "The print check starts at 10:30.", "Its latest start is 11:00.", (463, 133, 124, 39), "left")),
    "waits": half("light",
        ("Find a loop", "Three deliveries depend on", "other work in the same group.", (119, 64, 115, 23), "left"),
        ("Trace each need", "Proof needs Cover, Cover needs", "Title and Title needs Proof.", (124, 128, 465, 58), "left"),
        ("Test a different input", "Try a substitute for Proof and", "see what work could resume.", (505, 193, 85, 21), "left")),
}

if __name__ == "__main__":
    main()
