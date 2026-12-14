# Practice from your notes

Open **Rehearsal** and choose **New card** (⌥⌘N). Give the deck a name, write a question and answer, then save with ⌘S. A deck groups cards by exact name. Choose it in the toolbar to practice just that subject. Change a card’s deck in its editor.

## Start with a passage

- In **Library**, open a note’s actions menu and choose **Make study card**. Select a passage from the saved text, then choose **Use passage**. In a long document, search with **Find in source** and use ⌘G to move to the next occurrence. To start with a [Recall](Recall.md) result, open the passage and choose **More citation actions → Make study card**.
- In **Research**, select text in the source reader and choose **Study card**. You can also use the card button beside a saved highlight. A card links to the original Library note. Removing a highlight or its question leaves the card intact.
- In **Rehearsal**, choose **Add passage** from the editor. Select a note or search the saved Research highlights.

Choose **Hide phrase** and select just the answer. Check the question preview to make sure the remaining text gives you enough context. A repeated answer needs a longer phrase. Use **Question** to ask in your own words, then edit the answer if necessary. You can also make a question without a source.

A source selection can span several lines, up to 1,200 characters and 4,800 UTF-16 units. The blank is relative to that exact selection. Selections must include entire letters and emoji. Reading a source uses the saved local text.

## A short session

Set **Session size** to 1, 3, 5, 10, 20, 30 or 50 cards. Daymark remembers a separate size for each deck on this Mac. The **All decks** size serves as the default and applies to the dashboard. Use **Study** (⌘Return) for the current deck and search, or click the first due question on the dashboard. Overdue cards come first. Opening a card from the list lets you study it alone. A future day on the chart opens that day’s list even if it’s empty.

Try to answer, optionally typing in the box. Use Return to reveal the answer. The attempt stays in the view and disappears when you move on. Daymark saves only your own rating, its time and the resulting schedule. Read the next date on each button before choosing.

| Key | Rating | Schedule |
| --- | --- | --- |
| 1 | Again | Restart tomorrow. If at least two turns remain, try once more after two intervening cards. |
| 2 | Got it | Advance one step. |
| 3 | Easy | Advance two steps. |

The intervals are **1, 3, 7, 14 and 30 days**. A first **Got it** earns one day. A first **Easy** earns three. Reviews stop increasing at 30 days. Every retry is due again tomorrow. The dates follow the local calendar on the day you rate. A session keeps its original roster across midnight. Cards that become due later will be ready for the next session.

Use **Undo rating** (⌥⌘Z) during practice or on the completion screen to restore the previous due date. **Skip for now** (⌥⌘K) leaves that turn unrated. The completion screen lists cards rated **Again**, with shortcuts back to their passages. End a session at any time with Escape. Saved ratings survive relaunch. A new session starts from the remaining due cards.

## Look back at practice

Open **Study log** to see seven days of ratings for all decks or one deck. Select a bar to read that day’s entries, including retries. Use **Again** in the rating filter to revisit the questions you missed. A row opens the exact card and its full history. Move by seven days using the arrows. **Today** returns to the current week.

The chart counts individual ratings. A retry counts as a second rating of the same card. The day stays fixed when you travel. The clock time reflects your current time zone. Editing or moving a card keeps its history with its current front and deck.

## Check a source

An edit to the note, including its title, can invalidate the saved passage. The card moves to **Check source** and stays out of practice. Open it, compare the earlier passage with the current note and choose **Use current passage** if the same text still supports the question. Daymark offers this only for an unambiguous exact match. Otherwise select a fresh passage, choose a different note or keep an authored card as a standalone question.

The check covers the local note’s revision and exact text. You decide whether a passage supports a claim. A missing note never follows another note with a similar title. Restoring the original note can reconnect the card.

## Agent access

Use a citation anchor from **graph recall** to suggest a question, or supply the exact phrase to hide. A proposal always includes its original evidence. The desktop user can edit it, approve it with a checked passage or delete it. Only approved cards enter practice. A tool cannot approve a card or record a rating.

```sh
daymarkctl graph recall --query "ferry crossing"
daymarkctl rehearsal propose --anchor "$ANCHOR" --deck "Field journal" --blank "ferry crossing"
daymarkctl rehearsal propose --anchor "$ANCHOR" --deck "Field journal" --question "What connects the scenes?"
daymarkctl rehearsal list --scope proposals
daymarkctl rehearsal list --scope due --limit 10
daymarkctl rehearsal list --scope checkSource
daymarkctl rehearsal show --id "$CARD" --section answer
daymarkctl rehearsal show --id "$CARD" --section history
daymarkctl rehearsal log --day yesterday --rating again
```

The read tools are `daymark_rehearsal_list`, `daymark_rehearsal_show` and `daymark_rehearsal_log`. The log defaults to today. Filter one day by current deck or rating (`again`, `good`, `easy`). Lists accept `scope` values `all`, `due`, `upcoming`, `checkSource`, `proposals` and `paused`. Use `deck` for an exact name or `query` to search names and fronts. Lists default to 20 cards, with a maximum of 50. Continue from `nextOffset`. A normal read returns the question, deck and status. Request `answer` explicitly to include the answer and saved passage, or `history` to read ratings. The write tool `daymark_rehearsal_propose` requires write access and an unchanged Recall anchor. Repeating the same proposal returns the matching card. See [CLI and MCP](CLI.md) for permissions.

## Storage and removal

A card owns its deck name, question, answer, saved passage, source reference, optional blank, schedule and rating history. Editing the wording preserves the schedule. Pause a card from **Actions** to keep it out of practice. Deleting the card removes its rating history and saved excerpt together. The original note and Research highlights remain. Undo checks for newer changes.

A [full backup](Backups.md) contains cards and preferences. For [Workspace JSON](Portability.md), explicitly include **Rehearsal** to transfer cards, saved quotations, proposals and ratings. Include **Notes** to keep the live references. The cards contain private text even if you omit Notes. Import and selective recovery preserve existing cards. A due date is a civil day. The instant of a rating may display at a different local time after travel.

Hiding the widget leaves the page and reader actions available. Turning off Rehearsal hides those actions, navigation and search results without deleting the cards. Disabling Library removes its navigation and source-reader links. Saved quotations remain part of their cards. No reminders, scheduled jobs or external model calls run during practice.

## Design references

[Roediger and Karpicke’s retrieval experiments](https://journals.sagepub.com/doi/10.1111/j.1467-9280.2006.01693.x) informed the separate recall and reveal steps. [Anki’s study controls](https://docs.ankiweb.net/manual/studying) informed keyboard self-ratings and showing the next review date before committing. [Cepeda and colleagues](https://laplab.ucsd.edu/articles/Cepeda%20et%20al%202008_psychsci.pdf) studied how useful spacing depends on the intended retention interval. Daymark uses a fixed, transparent schedule with no personal model. The saved quote and coordinates draw on [W3C text selectors](https://www.w3.org/TR/annotation-model/#text-quote-selector) and Daymark’s Recall fingerprints.
