# People

Open **People → New person**. A name is enough to start. Add a role to tell two people with the same name apart. Use **Context** for the details you want to remember, such as a collaborator’s role on a project or a preferred way to review drafts.

Daymark never opens an address book or sends messages from this module. Profiles, logs and promises stay in your local workspace. The workspace may also be available to tools and clients you authorize.

![A directory with a seven-day chart, promises, incoming work and the last conversation](images/people.png)

## Who needs my attention?

The widget answers this question with a count of **people**. **Due** includes today and anything overdue. The next six columns count people on each date. A check-in and two promises with the same person on the same day count once. The same person can appear on several days. Click any column, including a zero, to see its list. A name opens that exact profile. **All people** opens the directory.

The directory lists people with the earliest dates first. Its week chart always covers everyone. Choose a day to reset search and show the matching people. You can also search names and roles with **⌘K**. Conversation text stays outside the search results.

| Filter | What appears |
| --- | --- |
| All | Everyone, including people with no dates |
| Due | At least one open deadline or check-in due by today. Choosing a future chart column shows that date only. |
| Promised | People you owe something, including promises without a due date |
| Waiting | People you’re waiting on, including requests without a date |

## Keep in touch

Choose **Log conversation**, select a day and channel, then add optional notes. **Add a follow-up** lets you save a promise or a request with that conversation. Press **⌘S** to save them together. Choose **History** for earlier entries and resolved follow-ups.

**Edit → Check in every** sets an interval of 1 to 365 local calendar days. It starts at the latest conversation, or the day you added the person if there is no log. **Next check-in** pins a specific date. A new conversation on or after it removes that one-time date and the usual interval takes over. Adding an older entry preserves a later check-in. If a check-in is due, the profile menu can defer it for a week. A check-in is a date in People. It creates no timer, calendar event or notification.

## Track a promise

Choose **Follow-up** and pick **I promised** or **Waiting for**. Give the item a title and an optional due date. Click the circle when the commitment is resolved. Reopen it under **History → Resolved follow-ups**.

- **Make task** creates one Inbox task with the title and deadline. Personal context, role, conversation notes and name stay behind. The original promise remains in People.
- If a matching task is already open, review it before linking or creating a separate task. The follow-up menu can also link an existing task with a different title. Use **Change task link** or **Unlink task** to repair a missing reference.
- A linked task keeps its own dates and progress. Finishing the task updates its label here. Resolve the promise yourself when it has been accepted or delivered.
- **Links** is for general references. Attach an existing task or Library note. Choose a title to open the live record. Removing a link leaves that record intact.

## Prepare a meeting

Choose **Prepare meeting** to review the context, unresolved topics and three most recent conversations. Select the topics to discuss. Choose whether to include the person’s name in the meeting title. **Draft meeting** opens an unsaved [Library meeting](Meetings.md) with the selected titles in the agenda. Only those choices cross into the draft. Context, conversation notes and linked documents stay in People. The draft has no attendees and sends no invitations.

## Bring decisions back from a meeting

When you save a [meeting with actions](Meetings.md), link the note from **People → Links → Link → Library**. Choose **Review actions** on that meeting. Every action starts on **Skip**. The owner is a label from the meeting. Choose **I promised** or **Waiting for** yourself.

![Reviewing actions from a linked meeting](images/people-actions.png)

Each selected action brings over its title and deadline. Check **Link task** to reuse an existing task if one is available. The original note and tasks keep their own content. People skips actions you already tracked, flags duplicate titles and asks you to shorten long actions in Library. If the note or a selected task changes during review, reopen the review to check its current contents. Undo reverses the whole selection.

The **Meeting** tag on a follow-up reopens its source note. Removing the note from **Links** drops that reference. The follow-up and any attached task stay in place.

## Privacy, recovery and removal

- The app’s Workspace JSON picker leaves **People** unchecked initially. Selecting People or Select all includes conversation history, context, commitments and link IDs. A whole-workspace archive and full database backup also include these records. Store exports in a private location. Select Tasks and Notes with People to restore links on another Mac. Missing targets remain unavailable until restored or replaced.
- Edits, deletion and task conversion offer Undo. A newer edit or another link can block Undo to preserve that work. Delete a person from the profile’s actions menu to remove their history and commitments. Linked tasks and notes remain. Older backup copies retain their contents.
- Turning off People in Settings hides its page, search results and widget. Turning off Tasks or Library removes the relevant linking controls. Module visibility leaves stored records and independent CLI/MCP permissions intact.

## Read or update through the CLI

Use the [CLI setup](CLI.md) for the executable path. The default MCP server offers the three read commands in this group. Read access can expose personal text. Choose a trusted client.

~~~sh
"$DM" people list --scope due
"$DM" people list --scope due --on tomorrow
"$DM" people show --id "$PERSON" --section open
"$DM" people show --id "$PERSON" --section history --limit 3
"$DM" people add --name "Min" --role "Editor" --cadence 14
"$DM" people followup --id "$PERSON" --ifVersion "$VERSION" --direction promised --title "Send proof" --due tomorrow
"$DM" people task --id "$PERSON" --ifVersion "$NEW_VERSION" --followUp "$ITEM"
~~~

**list** returns names, roles, dates and counts. **show** reads one profile with context by default. Use **open**, **resolved**, **history** or **links** for a specific section. History includes the actual conversation text. Links returns general reference IDs only. **actions** reviews one linked meeting. **collect** uses the returned digest and an action UUID to add one follow-up. Use the explicit linkTask flag only to reuse a task in that review.

~~~sh
"$DM" people actions --id "$PERSON" --note "$MEETING"
"$DM" people collect --id "$PERSON" --note "$MEETING" --ifVersion "$VERSION" --digest "$DIGEST" --action "$ACTION" --direction waiting
~~~

Every edit requires the latest version for that person. The CLI also supports **update**, **log**, **resolve** and **link**. Deletion requires the app.
