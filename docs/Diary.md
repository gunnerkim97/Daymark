# Write about a day

Choose **Diary** in **Reading & notes**. Start with a title, write directly on the page or open **Writing suggestions**. You can use Diary without a model. The book button in **Review** opens the selected date.

![A diary entry and separate lists for recorded events, plans and earlier memories](images/diary.png)

## Visit a date

Choose a day in the strip, use the arrows to move one day, or open the calendar to jump to another month. **Today** comes back to the current date. At smaller sizes, switch between **Entry** and **Moments**. The dashboard widget covers the seven days ending today. A filled dot means a saved entry and an outline means a local draft. Selecting a date opens it even when the page is blank.

![Diary widget showing saved and draft dates without personal text](images/diary-widget.png)

Press **⌘F** in Diary to search dates, titles and text across saved entries and drafts. Select a row to open that exact version. Use **⌘K** and search for **Find in Diary** from any page. General workspace search leaves out the contents of the diary.

## Save and come back

1. Write as many paragraphs as you like. Daymark keeps a draft locally after a short pause in typing. **Draft on Mac** means it has been recorded. **Unsaved** means the latest edit still needs to be written.
2. Choose **Save entry** or press **⌘S** to make this the saved version for the day. Writing more creates a draft alongside the saved entry. Open the day to resume a draft, or choose the saved row in Find to read that version.
3. If another editor saves the same date, **Compare** shows the latest saved entry and your draft. Choose **Keep both** to append the draft below the saved text, or **Replace saved entry** to use the draft. If the saved entry changes again, review both versions again.
4. Use the menu beside the status to discard the open draft or delete the displayed saved entry. Other drafts, independent copies and older backups have separate lifetimes.

An entry holds up to 4 KB of title text, 512 KB of body text and 64 distinct links. Dates are preserved as Gregorian calendar days across time zones. The current local time zone determines where a recorded completion or Focus session appears.

## Use work as a starting point

| Group | What you can draw on |
| --- | --- |
| Happened | Tasks checked off on the selected day, recorded Focus sessions that ended that day, and a highlight saved in Review. Breaks, running timers and zero-length sessions are excluded. |
| Planned | Open tasks scheduled for this date, the intention in Briefing and the next step recorded in Review. |
| Looking back | The latest saved entry on the same calendar date in earlier years, an entry from one week earlier, the most recent preceding entry, earlier Focus on a linked task, or up to two completed tasks from the same project. A previous highlight can fill in when there is no other history. |

These cards follow current records. For example, rescheduling an open task can change the plans shown for an earlier day. The text you saved stays as written. Disabling a source module hides its live material and keeps your independent words.

Use the menu on a moment to open the original record or add a factual line to the draft. Choose **linked sources** on the writing page to revisit a source or remove the link. If a source changes, the link can show the current version with a warning. Removing a link leaves the text you already inserted in place.

## Get suggestions

Choose **Try an example** in Writing suggestions to practice with two fictional tasks. Preview the request, use the built-in reply and review a question against its sources. The example never contacts a model or changes your entry.

![A built-in reply with source references and separate review controls](images/diary-reply.png)

### Without a model

Pick up to ten moments, then choose **Local prompts**. An empty selection gives you general writing prompts. Review a line, edit it and choose **Add to draft**. Saving the entry remains a separate step.

### With a model

1. Pick the moments you want it to see. **Ask a model…** uses one of the [connections in Agents](Agents.md). Pick a connection for this request. Choose questions, opening lines, or **Then and now** to connect earlier and current material. Choose the language of the sources, English or Korean.
2. Choose **Preview request**. Read the complete message, including all excerpts, source dates and instructions. Switch between **Full message** and **Selected records**. Verify the provider, model and destination with **Details**. The current draft is excluded. A selected earlier entry can contribute its title and first words, up to 500 characters in total. Other sources contribute up to 300 characters each. A 2,500-byte cap per excerpt can shorten either before the character limit.
3. Enable the one-request confirmation and choose **Send request**. The client or provider may keep the submitted material or bill the account. A local server may forward requests elsewhere. A signed-in coding tool may supplement the message with its own configuration and context. Cancelling cannot retract data already sent.
4. Choose **Review** on a suggested line. Compare it with each numbered source and edit the wording. A matching source number establishes only a reference. Check the dates and facts yourself. The list shows up to eight lines of 2,000 characters each. **View reply** shows up to 24,000 characters. When source numbers are missing or invalid, Daymark warns you and omits the source links.
5. Confirm the wording, then choose **Add to draft** to append a single paragraph. The other suggestions disappear when the sheet closes. Your original text stays in place. A change to a linked source blocks insertion until you review current material.

![Reviewing the complete message, model and destination before sending](images/diary-request.png)

## Privacy and transfer

- **On this Mac** the workspace is an unencrypted SQLite database. Full backups include current entries and unpublished drafts. Save a separate copy of any unresolved sync alternative you want to keep before backing up. Selective recovery can add missing saved entries. Finish drafts before moving between Macs.
- **[Device sync](DeviceSync.md)** leaves **Private diary entries** off by default. Enable it on both paired devices to exchange all existing and future saved entries, source references, unresolved versions and deletions. Drafts stay local. Turning sharing off leaves earlier copies in place. Review competing edits in **Sync devices → Choose between edits**.
- **Workspace JSON** leaves out drafts and starts with Diary unchecked. Select **Diary** individually to include all saved entries and their source links. The file is readable text. Protect it like your journal.
- **Agents** records a generic run, destination, connection, status and available usage. The Diary request, selected words and reply stay out of ordinary agent history. The chosen provider and CLI have independent policies.
- **CLI and MCP** have no ordinary tool to read the diary. The app keeps personal text apart from the [weekly review note](Review.md). Independently copied material follows the rules of its destination.
- **Memory** leaves saved diary entries private by default. Indexing a saved entry requires your direct authorization. Temporary drafts are excluded.

See the [design notes](research/diary.md) and [local checks](audits/diary.md).
