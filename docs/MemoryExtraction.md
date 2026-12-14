# Suggest relationships from a passage

Use this when a note or document contains a fact you want to find later. For example, “Mira will now lead the Harbor exhibit” could become a proposed link from the exhibit to Mira. The original sentence stays attached so you can check the meaning and direction.

## Pick exactly what the model may read

1. Turn on **Memory** and **Agents**. In Memory settings, select **Memory entries** and the sources you want to use. In **Agents → Connections**, add the [server or coding tool](Agents.md) you want to use.
2. Open a current relationship in **Memory**. Choose **Suggest relationships…** in Evidence. Select one or more passages. **Related** searches other approved sources on this Mac for shared words, linked entities and, where available, similar stored vectors. A match is a lead to check. Nothing is selected for you.
3. Choose **Change source** to browse every eligible record in the same project. Unassigned records have their own scope.
4. A click expands and selects a passage. Click the selection count to see all chosen passages. You can use up to six passages and 12,000 UTF-8 bytes in one request. A saved Diary entry or agent run needs a separate grant for its current version.
5. Choose a connection and select **Preview request**. Check the complete message, destination, model and credential source. **Passages** shows the original text with local source labels. **API body** or **Client input** shows the HTTP body or the coding tool's arguments and standard input. The preview reads no saved key.
6. Choose **Allow this request once**, then **Send request**. A provider may log the request, forward it or charge for it. Coding tools use their existing sign-in and may add their own context. Stopping a request cannot recall text already sent.

The extraction call uses only the selected passages and instructions. The application's automatic agent briefing, prior conversations, linked tasks and other notes are excluded. The ordinary Memory index remains usable without this step.

## Check what came back

- Use the header arrows or **⌘[** and **⌘]** to move between suggestions. Each shows a subject, relationship, object, category and source. Compare the exact highlighted quotation with the proposed relationship. Two names near each other can still produce the wrong conclusion.
- **Edit** lets you change either name, swap their direction, choose another relationship, mark an explicit negation or change the kind of memory. Use exact text from the excerpt for both names. **Check changes** runs locally and clears selection for the edited suggestion.
- An existing entity or an alias can resolve to a known name. Compare a possible conflict with the current evidence before deciding what to keep. A repeated or previously set-aside claim cannot overwrite an earlier review.
- Select **Keep as a proposal** individually, then **Save for review**. A different source can support an existing unreviewed model proposal. This writes the chosen entries together. Go to **Memory → Review** to confirm, correct or reject each one. Closing the sheet discards unsaved suggestions.

## Storage and limits

Agents keeps generic status, the selected connection, model and available usage. It omits the selected words, reply, progress text and provider-generated names. A saved proposal includes its source passage, location, record identifier, version and extraction-run identifier in the local database. Full backups preserve these records.

Editing, disabling, excluding or deleting the original source removes the old version's support from authorized Memory results. Forgetting one relationship concerns that claim alone. Exclude the source to withdraw its support from all related claims. Earlier saved proposals, backups, provider logs and independently copied material can still exist. Deleting an agent run removes its activity and usage. It does not delete a proposal you separately chose to save.

The model must return up to twelve structured suggestions. Daymark rejects fabricated quotes, unsupported fields and suggestions with no matching names. It may miss useful links spread across paragraphs or expressed as paraphrases. Use the regular Memory editor when you want to restate something yourself.

See [the implementation and verification notes](research/memory-extraction.md).
