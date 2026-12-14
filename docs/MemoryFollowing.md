# Follow a question

Keep an eye on a decision without keeping a second copy of its evidence. Suppose the venue still needs to confirm where prints will be stored. Follow “Exhibition storage” now and compare results after each meeting. You can start before the first answer arrives.

## Make the first comparison

1. Choose a project in **Memory**, or leave the scope at all projects. Open **Following → New question**. From Search, **Follow this question** carries your text and settings into the editor.
2. Enter a question. Choose a category if helpful and a context budget of 500, 2,000 or 8,000 estimated tokens. Press **Command Return** for **Preview evidence**.
3. Open any claim to inspect its current sources. **Edit** takes you back to the text. Only **Follow question** saves a new question.
4. Later, choose **Check all** for the current project or open one question. Filter by **Needs review**. Use **Changed** to see additions and revisions or **Conflicts** to see claims that currently disagree.
5. Choose **Use this comparison** to replace the reference set. You can come back to a disputed claim several times before deciding. Opening a question, inspecting evidence or stopping a check preserves your last accepted comparison.

| Indicator | How to read it |
| --- | --- |
| New to results | A claim entered this set. An older claim can move into the budget. |
| Revised | The same relationship has different evidence, text or review information. |
| Conflict changed | A current disagreement appeared or disappeared. Clearing a conflict alone cannot verify the remaining claim. |
| Left the results | Previous positions only. The source may be unavailable, expired or below the current cutoff. |
| Moved in ranking | A claim stayed in the selected results at a different position. Moving alone leaves the change count at zero. |

Changing the question, category, budget, Memory access or search method can start a fresh comparison. Review it before saving. The project belongs to the question. Switching projects shows the questions saved for that scope. The all-projects view lists only questions saved for the whole workspace.

## What stays on this Mac

Checks run on request. They use the current authorized Memory index, including on-device embeddings when available. They bypass even the optional loopback embedding server. No request to an agent, retrieval log entry, background monitoring job or notification is created. Results are limited by ranking, the selected budget and a maximum of 32 claims. A check cannot inventory every source change.

The question itself is readable in the workspace and full backups. Daymark also saves its filters, date, scope and version information, ordered claim fingerprints salted per question, and conflict flags. The comparison does not save original passages or older result text. Treat the question as private text. Keep sensitive details out of it. The fingerprints support comparison and do not encrypt the workspace.

Use the question’s menu and **Stop following…** to delete it. The tray at the top of Following also lists questions from unavailable projects. When Memory indexing is off, use **Manage saved questions** on its start page. Removing a question leaves original records and earlier backups alone. CLI and MCP clients cannot list, read or change these saved questions.

## Verification

Run `make check` for source changes, conflicts, revocation, stale snapshots, scope restrictions and deletion. Run `scripts/check-memory-following.sh` for offscreen light and dark interactions in temporary workspaces. The narrow fixture uses a Korean question. The test opens the removal screen while indexing is off and invokes the same deletion service without accepting a system dialog.
