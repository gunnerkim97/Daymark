# Decision updates

When a plan changes, use Decision updates to see who still has the earlier instructions. Daymark keeps a private log on this Mac. A person records what happened. Daymark never sends a message, checks an inbox or assumes anyone read a change.

## Try a change of venue

1. Open **Decision updates** and choose **New decision**. In [Library](Decisions.md), record “Meet at the west gate” for Saturday’s cleanup. Keep the directions to share in the title. Put the reason and private background in the other fields.
2. Open that decision in **Decision updates**. Choose **Add person**. Use a temporary label such as “Driver” or link a profile from **People**. Add “Greeters” too.
3. Select the Driver’s v1 cell, choose **Told**, check the date and save. Leave Greeters unknown. The first row awaits a reply. The second still needs a first conversation.
4. Choose **Revise** and change the decision to “Meet at the east gate.” Return to the topic. **To tell** includes both rows, for different reasons.
5. Select Driver to compare west and east. **Copy update** puts the two titles on the system clipboard. Greeters only needs the current wording. Check the text before copying, especially if your clipboard syncs to other devices. Copying has no effect on the log.
6. After speaking to someone, mark the relevant version **Told** or **Acknowledged**. Select a name to work on the latest version, a cell to correct a prior entry or a version heading to read the source in Library.

## Read the grid

| Latest status | Meaning | Next action |
| --- | --- | --- |
| Needs update | The person heard an older version. | Compare their last known wording to the latest version. |
| Not yet told | No conversation has been recorded. | Review the current decision. |
| Told | The latest version was shared. | Record acknowledgment when appropriate. |
| Acknowledged | The person confirmed this version. | Review again if the decision changes. |
| No update needed | You explicitly skipped a revision for someone already informed. | A new revision prompts another review. |

**Unknown** removes that version’s event. Dates must follow the revision dates, occur in version order and never be in the future. Skipping needs a reason and an earlier conversation. A skipped revision does not replace what the person last heard. If the latest title is unchanged, the prepared text reports the review once. Compare the rationale in Library for changes to details beyond the title.

A person involved in two decisions can contribute twice to a total. **To tell** and **Waiting for replies** are separate widget views, each with five sizes. A count opens the corresponding filter. A row opens the exact decision under that filter. The dashboard omits participants’ names but can show decision topics.

## Access, removal and recovery

- A temporary label belongs only to one log. A profile link follows its current name and role. Disabling People hides linked rows and removes them from counts. Disabling Library or Decision updates stops access to logs. Turning modules back on leaves the records intact.
- If history is retired, broken or inconsistent, review the original. Daymark blocks preparation and counts for that topic. No previous decision title or rationale is copied into the conversation record.
- Select a participant and use **Remove** to delete their history for the topic. **Options → Clear conversation log** removes all its participants, including hidden links, without deleting a decision or profile. Changes have a short-lived Undo action. Undo checks for a competing change before writing.
- A workspace backup preserves the private logs, labels, dates, skip reasons and sharing choices. Keep the backup private. Conversation logs are excluded from the portable archive and Memory.
- **Options → Share counts with tools** allows totals for this topic and its future versions. The CLI command `daymarkctl updates status` and read-only MCP tool `daymark_updates_status` return only topic count, corrections, first conversations and pending replies. Small totals may still identify someone. Sharing is off initially. Revoke it from the same menu. Existing access to separate Library and People tools is independent.

## Local verification

Use `make check` for the core, CLI and both MCP revisions. On a Mac, exercise the hidden native controls and render actual fixture screens with the following commands.

```sh
DAYMARK_EMPTY=1 DAYMARK_PAGES=dashboard DAYMARK_UPDATE_CHECKS=1 scripts/preview.sh decisions-flow 1080 840
DAYMARK_PAGES=updates,updatesGrid,updatesChange,updatesCards scripts/preview.sh decisions-light 1220 832
DAYMARK_DARK=1 DAYMARK_LONG=1 DAYMARK_LAYOUT=horizontal DAYMARK_PAGES=updates,updatesGrid,updatesChange scripts/preview.sh decisions-dark 610 555
```

The preview disables the real clipboard. Unit tests compare the exact text prepared for copying and simulate edits from a second connection.
