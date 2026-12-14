# Desks

When the project changes, it helps to reopen the exact work instead of remembering a list of windows. A desk collects a Daymark starting point, a saved dashboard layout and up to 20 documents, folders or web links. Each part is optional. Choose at least one.

![Four desks for different phases of a publication](images/desks.png)

## Make a desk

1. Arrange your dashboard, then use **Dashboard layouts → Save layout as…** if you want to keep that arrangement.
2. In Desks, press **⌥⌘N**. Name the desk and leave yourself a short instruction for the next session.
3. Choose one project, task, note, research question, agent run or routine. A disabled module hides the title of its linked record.
4. Drag documents, folders or links into the resource area. You can also select them in the file picker or paste a web address. Sign-in URLs, applications, scripts and aliases are unsupported. Avoid links that contain secrets, including temporary access tokens.
5. Save with **⌘S**. The options menu can duplicate an arrangement. Copies start with tool sharing off.

## Come back

The dashboard shows the three most recently used desks, or six at full width. Each entry opens the exact review. Search by desk name with **⌘K**. Within the Desks page, **⌘F** also searches the instructions and resource labels.

![A desk review showing two websites still unchecked](images/desk-review.png)

Choose the starting point and layout independently. If you only want the layout, you can also go to the dashboard. Changing a layout offers Undo. Daymark leaves other apps and windows alone.

External items start unchecked. **Select ready** skips changed, moved, unsupported or missing files. Review the actual destination and check each changed or moved file individually if appropriate. A replacement at the same path needs a new selection in **Edit desk**. Some document editors save by replacing the original file. **Check again** refreshes the file checks and clears your selection. Websites are checked for address format only.

Choose **Open selection** to send those items to Finder, the default document app or the web browser. Daymark requests background opening. An app or website can still show windows, contact services or redirect. An opening count means macOS accepted the request. It cannot guarantee that the content loaded. A partial failure lists the skipped items. Opening a desk never starts a routine or a model run.

## Tools and storage

The **Let tools read** checkbox applies separately to each desk. It grants access to its name, ID, counts by resource type and whether the desk has a starting point or layout. Agents cannot launch or edit desks through the CLI or MCP. Sharing a project or note through other tools remains a separate decision.

    daymarkctl desk list
    daymarkctl desk show --id DESK_ID

The SQLite database and its full backups contain your instructions, web addresses, file paths and bookmarks. Keep them private. The external files remain in their original locations. Workspace JSON and selective recovery omit desk definitions. Moving a workspace or replacing a disk can require selecting files again.

Turning off Desks preserves its saved definitions. Delete a desk to remove the definition from this workspace. Undo is available until a subsequent change makes it unsafe. Deleting a desk leaves its files, layout and Daymark records in place.
