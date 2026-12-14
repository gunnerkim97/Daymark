# Workspace map

Choose **Map** from the sidebar or the top bar. It joins six kinds of work with saved relationships. It works offline. [Design notes](research/workspace-map.md) explain why it starts with a small neighborhood.

![Links from a selected task to its project, research, notes and a worker](images/workspace-map.png)

## Follow a connection

1. Choose **Find item**, type part of a title and press Return. You can also choose **Show connections** from a record’s action menu. The widget opens its displayed starting point or a specific neighbor.
2. Read each card from the center outward. A note that says **Attached to** points to its task. On the same task’s map the note says **Has note**. Choose a card to center the map there. Use the back arrow to retrace your steps. Choose **Open** or **Edit task** for the original item.
3. Filter by kind or page through the neighbors. A dashed line marks a written reference such as [[Interview highlights]] when it resolves to one note. A title that matches two different notes creates no connection.
4. Choose **List** or the link count to inspect every relationship. The number counts distinct neighboring items. A pair of notes that link to each other counts once, with two directions visible in the list.
5. Choose **Find route** to trace the shortest connection to another item, up to eight steps. The stops menu lets you exclude kinds between the two endpoints. For example, exclude Projects when looking for more than a common project. **One step further** suggests two-link destinations when there is space below the map.

If you start without selecting a record, the map favors recent items with several kinds of neighbors. You can always choose an isolated item. Disabling a module removes its records from the desktop map, including intermediate stops, and keeps the records in the workspace.

## What is linked

| Item | Saved relationships |
| --- | --- |
| Project | Member tasks, agent run used for an outline when kept |
| Task | Project, prerequisites, next occurrence |
| Library note | Attached task, meeting action, linked or referenced note, cited evidence, previous decision |
| Research question | Task, source notes, saved answer |
| Agent run | Task, selected notes, parent in a conversation |
| Routine | Associated task, notes and agent runs from recorded attempts |

The map describes the current workspace. Renaming a note changes how written references resolve. Removed items disappear, and hidden or missing items cannot join a route. A link to an old run identifies a selected source. The note’s current contents may have changed since the run. Use [Decisions](Decisions.md) to check the integrity of evidence for an explicit choice.

## Command line and MCP

All three commands are read-only. Use [daymarkctl](CLI.md) to get IDs and run a query.

~~~sh
"$DM" map find --query "interview" --connected true
"$DM" map around --kind task --id "$TASK" --filter note
"$DM" map route --kind question --id "$QUESTION" --targetKind project --target "$PROJECT"
~~~

Tool kinds are project, task, note, question, run and routine. Results include shortened titles, labels, saved directions, local links and distinct neighbor counts. They omit note bodies, full prompts, output and API keys. Run titles can include part of a request. Tools with database access can see records independently of desktop module settings. The optional through array restricts intermediate kinds. The default limit is eight hops, with a maximum of sixteen. A missing route returns found=false.
