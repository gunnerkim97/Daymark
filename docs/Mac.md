# Daymark on macOS

## Find a module

Click the Daymark symbol or press **⇧⌘U**. Search by name or by what you want to do, such as “schedule” or “check in”. Press Return to open the highlighted card. Use the Plan and Workspace tabs to narrow the list.

![Two columns of searchable module cards with favorite controls](images/modules.png)

Choose a star or use the contextual menu on a page in navigation. The **Favorites** tab lets you move a page earlier or later with the arrow buttons. Favorites come right after Dashboard in both layouts. The compact bar keeps the current module visible and offers an ellipsis to open the full list. Number shortcuts and the widget grid keep their own order.

In sidebar mode the workspace is grouped by purpose. Click a group heading to expand or collapse it. **Option-click** to open just that group. For more options choose the ellipsis beside the sidebar button. The active page stays visible in a folded group. Folding leaves dashboard widgets and module switches alone. The Workspace tab of the module browser also lets you filter by these groups.

Use **Manage modules** for disabled features. Turn a favorite back on to restore it to its saved place.

See [Focus](Focus.md) for task steps, break timers and session notes.

## Search from any app

Press **⌘K** in Daymark. To reach your work from another app, use Search in the Today menu or choose a shortcut under **Settings → This Mac → Search Daymark from any app**. Keep Daymark running. This shortcut works independently of Quick Capture. macOS may already use a combination, in which case you can choose another. Opening a result brings the main window forward. Press **Esc** to dismiss the panel.

![Search showing a prerequisite task and the link that led to it](images/quick-find.svg)

Search by title, body text or #tag. Within the panel, choose **Connections** or press **⌘G** to concentrate on linked records. A result can follow a task dependency, project, note or research link without repeating the query in its title. Check the explanation under the result. Press **Return** to open it or **⌘J** to choose an [action](SearchActions.md).

Graph results require a current [Memory](Memory.md) index, enabled modules and authorized sources. The default panel and Connections read the index without contacting a model. A missing or stale index leaves ordinary search available.

### Search by meaning

1. Open **Memory → Choose sources**. If Memory is already on, open **Manage memory** (the three-dot menu) → **Memory settings**. Under **Sources**, select **Tasks**. Include **Projects** to find tasks assigned to a project.
2. Under [Embeddings](Embeddings.md), choose **Apple English** or **Apple Korean** for one language. To search across English and Korean, use **Qwen3 on this Mac**. It requires Apple silicon, a build with the Qwen helper and [separately installed weights](Embeddings.md#use-qwen3-on-this-mac).
3. Click **Enable memory** or **Save changes**, confirm and wait for indexing to finish.
4. Press **⌘K**, choose **Task** from the **All** menu and press **⌘Y** for **Meaning**. Type a description and pause briefly. Select a **Similar** result and press **Return** to check the original. Some rows show an excerpt. Press **⌘Y** again for ordinary matches to the same query.

The floating search panel uses the same controls. You can also search authorized projects, notes, research questions and routines. If you remember exact words from a task title, notes or checklist step, try ordinary **⌘K** search even while indexing is underway.

For example, the task **Visit the district office** has a note about renewing a passport. With Qwen3 installed, typing `여권이 만료되기 전에 갱신하고 증명사진 찍기` found that task first in the [example workspace](PackagedQwen.md#check-the-native-search-window).

![A Korean query about renewing a passport finds an English task through its notes](images/meaning-task.svg)

The query stays on this Mac, even if you configured a server for Memory. The panel never sends partial input to that server, starts an index rebuild or saves a search receipt. It tells you when a model or index is unavailable. For a configured server, use **Memory → Search** and review the request there. Similarity can suggest an unrelated passage, so check the source before relying on it. In the [Mac search study](audits/mac-meaning.md), every query with its target removed still returned suggestions.

When letters came from the wrong keyboard layout, use the keyboard menu beside the search field to preview a Korean or English correction. The menu changes only the text you choose. **Undo keyboard change** restores the previous query until you edit it.

To use the same tasks or notes on another device, [pair your devices](DeviceSync.md). Each device rebuilds its own view of the links it can see.

## Today in the menu bar

In **Settings → This Mac**, turn on **Keep Today in the menu bar**. A running or paused focus timer appears even with the switch off. Click the icon to see today's planned progress, the current and next time blocks, and flexible or missed work. A block that began yesterday stays visible while it runs. A task due today may appear here even if you haven't scheduled it. The progress count uses tasks assigned to today.

Choose a task title to edit it, its circle to complete it, or the play button to focus for the shorter of its estimate and the default session length. To pause or finish an active session, use the same popover. Closing the main window keeps Daymark running. Quitting ends menu access until relaunch.

## Check agents without opening the main window

Switch to **Agents** inside Today. **Live** shows queued, running and blocked workers. **Needs you** shows requests for input. **Recent** lists the eight most recently updated finished runs. Choose a worker to open that exact run. The task link below it filters [Status](WorkerStatus.md) to all workers on the same task. Status summaries and comparison requests stay out of the worker count.

![Worker cards and direct task links in the menu bar](images/menu-agents.png)

**Settings → This Mac → Show active agents in the menu bar** is optional and starts off. With it on, a waveform shows the number working. A raised hand takes its place when one or more workers need you. That count covers only blocked workers. The regular timer has priority during Focus. When the last worker finishes the item disappears unless Today is pinned or a timer is running.

A **Summary** tag appears only for a current, completed model summary. Otherwise you see the last reported activity. The menu makes no model requests. Worker names and messages appear only inside the popover. Turning off Agents hides the switch, tab and indicator.

## Capture a selection

The packaged Daymark app advertises three [macOS Services](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/SysServices/Articles/providing.html). Use the installed copy in Applications. Select plain text in a Mac app and look under **Services** in its application or contextual menu. If needed, use **System Settings → Keyboard → Keyboard Shortcuts → Services** to enable the entries or give them shortcuts.

- **Add Tasks in Daymark** opens Quick Capture for one line. Longer selections or multiple lines open a list for review. A project already open in Daymark can supply the default project.
- **Save Selection in Daymark Library** opens a draft. A web address by itself becomes the source. No website is fetched.
- **Edit by Example in Daymark** previews a table of up to 3 MB with its headings in [Transforms](Transforms.md). The original selection stays unchanged.

You choose whether to save. The service receives the selected text on its own pasteboard. Task and Library selections are limited to 512 KB. Existing sheets take precedence over a second incoming request. The development bundle omits service and URL registration.

## Link to work

Use **Copy Daymark link** in a task, note, project, research question or routine menu. In an agent run, use the link icon. These are local shortcuts. A recipient needs the matching record in their own workspace.

| Address | Destination |
| --- | --- |
| `daymark://today` | Tasks for today |
| `daymark://planner/2027-03-15` | A local calendar day in Planner |
| `daymark://task/UUID` | Existing task editor |
| `daymark://view/UUID` | Saved task view |
| `daymark://note/UUID` | Library note |
| `daymark://project/UUID` | Project timeline or task list |
| `daymark://question/UUID` | Research question |
| `daymark://run/UUID` | Agent run |
| `daymark://routine/UUID` | Routine details |
| `daymark://capture?text=Review%20a%20proof%20tomorrow%20%23print` | Editable task draft |

Replace UUID with the record's identifier. Use the **Open URLs** action in Shortcuts, or run `open 'daymark://today'` in Terminal. URL-encode capture text, including number signs and ampersands. Limit it to 4 KB and keep sensitive material out of URLs. Another application can register the same [custom scheme](https://developer.apple.com/documentation/xcode/defining-a-custom-url-scheme-for-your-app), and URL history can persist outside Daymark.

Links support navigation and drafts only. They cannot apply changes, schedule a routine, call a provider, open a file or switch on a disabled module. For structured, authorized writes use [daymarkctl](CLI.md).
