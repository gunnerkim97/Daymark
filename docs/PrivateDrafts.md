# Private drafts

Get help rewriting a message without including the names, amounts or other details you mark. Daymark keeps the original and its restoration values in the open window. Only the marked parts are replaced. Read everything that remains before sharing it.

## Try a rewrite offline

Choose **Private drafts → Try an example**. The sample asks a colleague for a revised bid and marks four details. Open **Preview request**, check the complete message and choose **Use example reply**. This uses a built-in response. It requires no model account and creates no agent history.

On the **Review** page, choose **Show values** and compare the original with the revision. Open **Changes** to keep an individual original passage. The example deliberately changes “by Friday” to “after Friday.” The Friday marker survives, but the deadline changes. Select the original wording for that passage and check the whole sentence in **Full text**. In a narrow window you can switch between **Original** and **Revision**.

![Choosing the original deadline while reviewing a fictional example](images/private-drafts.png)

## Use your own text

1. **Write.** Enter up to 12,000 characters of plain text and press ⌘Return. The draft stays in this window when you visit another module. Keep the window open until you finish.
2. **Protect.** Select a name, figure, address or other detail. Use Shift and the arrow keys to adjust the selection. Click **Protect selection** or press ⌃⌘M. **Protect all** can mark repeated text, including matches inside words. Each occurrence gets its own marker. Check the highlighted text and use the removal button to correct mistakes.
3. **Check the rest.** **Suggestions** finds some web links, email addresses and numbers on this Mac. Select a suggestion to locate it or use + to protect it. Names, different spellings, most addresses and revealing background details can go undetected. An unmarked exact repeat of a protected value blocks preview. Check other forms yourself.
4. **Preview.** Press ⌘Return. Choose a tone and a destination. Review the complete message, including the markers. Changing the destination or tone creates a fresh request. Check the acknowledgment only when the full text is appropriate to share.
5. **Exchange.** Use **Copy request** to move the masked message to a fresh chat yourself, then paste back the entire response block. Or select a saved HTTP connection and click **Send request**. The two options have different storage and billing consequences.
6. **Review.** Verify each detail in its new context. A valid marker establishes its position and order on a line. It cannot establish that the meaning is right. Open **Changes** to choose original passages. The editor underlines changed words. Each choice covers the passage between two marks or at either end of the draft. **Show values** restores the details locally for inspection. Confirm the wording and choose **Copy restored draft**. The intended recipient receives nothing from Daymark.

A draft holds up to 96 separate marks. Each mark must stay on one line and cover complete characters. Daymark converts Windows and classic Mac line endings to line feeds. Reserved ⟦ and ⟧ brackets, certain invisible characters and direction controls require cleanup. A reply needs matching opening and closing lines, all original line breaks and the same markers on each line in their original order. If a reply fails, check the local copy for missing markers, extra remarks or a code fence. You can correct the copy and check again. An assistant can still introduce false information.

## Choose what travels

| Action | Destination | What persists |
| --- | --- | --- |
| Prepare, mark or review a draft | The current window | The original, restoration values and choices stay in memory. The dashboard shows the stage and count, with no draft text. |
| Copy a request | This Mac’s clipboard | A local clipboard manager can retain the masked message. Any chat you paste it into has its own history. |
| Send a request | The exact server and model shown in Preview | [Agents](Agents.md) keeps a masked request, the server's reply and available usage. Authorized tools and full SQLite backups can read this history. Servers may log requests or route them elsewhere, including when Daymark connects to a local server. Model charges can apply. |
| Copy the result | This Mac’s clipboard | A local clipboard manager and apps you paste into may retain the restored text. |

**Private drafts uses one fresh request.** A saved API or local HTTP server receives the displayed message without any task, notes, previous chat or tool definitions. Use **Agents → Connections** to set up a server. Signed-in coding tools can add their own environment or project context, so they are unavailable as direct destinations. An ordinary follow-up in Agents is a separate conversation using the masked history. It has no access to the restoration values.

**Discarding is final.** Choose **Discard**, close the Daymark window, quit the app or disable Private drafts to drop the original and restoration values. Turning off only its widget keeps the open draft. Ending a pending request cannot recall a message that reached a provider. Delete the saved masked run separately in Agents if needed. Existing backups, clipboard copies and external account history have their own lifetimes.

No Workspace JSON export, CLI command, MCP tool or backup can reopen the original private draft. Pasting the restored text into a saved note or another app creates a separate copy. This feature offers selective masking and local review. It cannot guarantee anonymity, erase system memory securely or control other software on your Mac.

See [design and verification notes](research/private-drafts.md) for the boundaries and test cases.
