# Follow a connection across notes

In **Library**, choose **Paths** to start from the current note. This view works locally and uses the same saved links and unique written references as [Map](Library.md). It can trace connections through more than one note.

## Try it with the sample project

1. Open **North bank walk**, then choose **Paths**.
2. Choose **Paper and binding** from the map or the list. The path passes through **Field journal outline**, which links to both notes.
3. Read each card and its connecting label. Choose the arrow on a card to open that exact note in the Library, or reverse the path with the button between the two note fields.
4. To explore a different pair, select **From** with ⇧⌘F or **To** with ⌘F. Search by text or tag. Use the arrow keys and Return, or click a result. Notes with matching titles include a short ID in search results.
5. Choose **Linked notes** to return to the overview. Press Esc to close the sheet.

The overview draws up to three neighbors and three of their connections. **List** gives the keyboard-accessible route to the whole displayed group. Both views use a tree with one parent per note, so a cycle cannot cause the same note to appear twice. Up to 23 nearby notes appear within four steps. The destination search can reach past that group. Use **Map** on an individual note to see every direct connection.

## Read the evidence

| What you see | How Daymark knows |
| --- | --- |
| Links to or linked from | A saved link connects the two note IDs. The arrow indicates its direction. |
| Mentions in text or mentioned by | A written reference such as `[[Paper and binding]]` resolves to one title in the Library. An ambiguous title gives no connection. |
| Linked both ways | The notes point to one another through saved links, written references or both. |
| Suggested | A dashed amber line identifies a shared tag or the same surviving task. A shared tag does not prove that one note cites another. |

**Include suggestions** starts off. When enabled, the overview lists up to eight possible destinations in a separate section. A search checks authored links first and only considers suggestions if it finds no linked path within the step limit. A shared task appears only while Tasks is on in the app. Turning on suggestions never saves a link.

## Bring selected evidence to an agent

With Agents enabled, check the notes to include or use **Select path** when the whole path fits. A draft can include up to six notes. Choose **Ask an agent** to open [the request composer](Agents.md). The initial draft contains only the checked note IDs in path order and a generic research prompt. No task, adjacent note, or other endpoint is attached implicitly. Review the actual excerpts and destination in **Preview request** before choosing **Run**. Opening a path or composing a request never contacts a model.

The set of checked notes is temporary. Changing the path or updating the underlying Library can clear the selection. An open request draft has its own selection. The graph is rebuilt from the current workspace, so there is no separate index to back up, sync or restore.

## Read from the CLI or MCP

Use note UUIDs from **note list**. For the examples below, set DM to the bundled daymarkctl executable and replace the two ID variables with real Library note IDs.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
"$DM" note list --query "paper"
"$DM" graph cluster --id "$FIRST_NOTE_ID" --hops 4 --limit 24
"$DM" graph path --from "$FIRST_NOTE_ID" --to "$LAST_NOTE_ID"
"$DM" graph path --from "$FIRST_NOTE_ID" --to "$LAST_NOTE_ID" --suggestions true
```

The [read-only MCP tools](CLI.md) are `daymark_graph_path` and `daymark_graph_cluster`. A path returns ordered note excerpts and edges. Each edge carries the previous ID, next ID, relationship kind, reason and an explicit `isSuggestion` flag. A suggestion also identifies the shared task ID or the matched tag text, up to 100 characters. A note excerpt includes its ID, title, origin, update time, distance and optional source URL. Use `note show` for the full text. The separate `graph context` command retains its one-hop scope.

Each search uses at most 12 steps, with a default of eight for paths and four for clusters. A cluster accepts 1–128 notes including the start and reports `hasMore` when clipped. A path examines up to 4,096 distinct notes and 48,000 candidate connections per pass. For equal-length alternatives it uses discovery order. A failed search returns no excerpts from discarded branches.

| Path status | Meaning |
| --- | --- |
| `found` | Each connection can be inspected. A route from a note to itself has zero steps. |
| `disconnected` | No connection exists under the selected relationship rules. |
| `hopLimit` | The selected step limit prevented further exploration. |
| `searchLimit` | The bounded search stopped at a large group. Pick an intermediate note to narrow the search. |

A missing note ID or an invalid limit is an error. No path tool changes the workspace, launches a model or fetches a website.
