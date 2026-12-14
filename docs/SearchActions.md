# Act on a search result

Press **⌘K**, type a few words, then use the arrow keys to select a result. **Return** opens it. For other actions press **⌘J** or click the ellipsis beside the result. **Esc** returns to the same search. Each letter in the action panel works without a modifier while that panel is open.

![Actions for a task with a scheduled start, worker activity, linked passages and a dashboard shortcut](images/search-actions.png)

| Key | What it does when available |
| --- | --- |
| Return | Opens the item. For a milestone, opens its project on the milestone date. |
| F | Opens Focus with the task selected. Start the clock when ready. |
| S | Shows the date in Planner. |
| A | For a task or note, opens an agent draft for review. For a routine with a previous agent run, opens that run. |
| W | Shows worker activity for the task. |
| H | Opens the [bookmark](Handoff.md) for a task or prepares a new one. |
| G | Opens a task’s dependency map. |
| M | Opens the workspace map at this item or a milestone’s parent project. |
| R | Limits Recall to the selected task, project or note. |
| T | Opens the linked task or a project’s tasks. |
| N | Opens a new task draft inside a project. |
| L | Opens a research question’s saved answer. |
| B | Opens the previous reply on a conversation branch. |
| V | Opens saved view management. |
| P | Pins a live card to Dashboard or removes it from the current layout. Use ⌘Z during the Undo notice. |
| C | Copies a local Daymark link. For a milestone the link opens its parent project. |

The available actions depend on the item and enabled modules. If the item changes just before your selection, review the refreshed choices. The panel never starts a model request. See [Search performance](SearchPerformance.md) for how query results stay current.

## Design notes

[Alfred’s Universal Actions](https://www.alfredapp.com/help/features/universal-actions/) demonstrates the convenience of choosing the object first and then choosing an action. In Daymark, a result keeps its ordinary Return behavior. A separate panel shows only actions with a usable destination and a short preview that identifies the selected record.
