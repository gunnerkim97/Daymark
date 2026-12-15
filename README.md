# Daymark

**[Download Daymark 1.0.0 for Mac](https://github.com/gunnerkim97/Daymark/releases/download/v1.0.0/Daymark-1.0.0.dmg)** (DMG, 118 MiB) · [Release notes](https://github.com/gunnerkim97/Daymark/releases/tag/v1.0.0) · [SHA-256 checksum](https://github.com/gunnerkim97/Daymark/releases/download/v1.0.0/Daymark-1.0.0.dmg.sha256)

Requires macOS 14 or later on Apple silicon or Intel. Open the DMG and drag **Daymark** into **Applications**. Apple hasn’t notarized this build, so macOS may [block it on first launch](#open-the-mac-app).

**An open-source, local-first planner for Mac, iPhone and iPad.** Find a task from a half-remembered detail. Follow the notes that explain a decision. Give two agents the same assignment and see exactly where they disagree.

[Search and the knowledge graph](#search-and-the-knowledge-graph) · [What agents can do](#what-agents-can-do) · [Build your own module](#build-your-own-module) · [MIT License](LICENSE) · [한국어로 시작하기](docs/StartHere.ko.md)

![A sample Daymark dashboard with today’s tasks, scheduled time, a focus clock, notes and a weekly review](docs/images/dashboard.png)

The planner works offline without an account. The Mac app adds a knowledge graph, agent tools and **44 optional modules**. Choose what to use and which records to sync. Screenshots use disposable examples. Agent replies and usage figures are samples.

[Requirements and first project](DAYMARK.md) · [46 annotated Mac screens](docs/VisualTour.md) · [iPhone and iPad tour](Mobile/README.md) · [Build instructions](#build-from-source)

## Search and the knowledge graph

**You remember a passport renewal. The task is called “Visit the district office.”** Its notes mention renewing a passport and getting a photo. With the local bilingual model, typing `여권이 만료되기 전에 갱신하고 증명사진 찍기` can find that English task even if you forgot its title.

Press **⌘K** on Mac. You can also [set a shortcut that works from any app](docs/Mac.md#search-from-any-app).

| What you remember | What to try | Why it works |
| --- | --- | --- |
| A word or tag | Type in the search box | Daymark checks the text. This works with Memory off. |
| Another task | Press **⌘G** for Connections | Searching for *Orchard* can find *Reserve the macro lens* because the field guide depends on it. |
| The idea, in your own words | Press **⌘Y** for Meaning | A local model compares wording as you type. Open a result to check the original. |

![A Korean description of passport renewal finds Visit the district office through the task notes](docs/images/meaning-task.svg)

### What is a knowledge graph?

Imagine three cards on a table. One says **Riverside exhibition**, one says **cyanotype**, and one says **UV glass**. Put an arrow between two cards whenever a note tells you how they fit together. The cards and arrows are a knowledge graph.

The installation note says the exhibition features a cyanotype, a blue photographic print. The care note says that print needs UV glass. Follow both arrows and you know which glass to order. Take away the care note and the glass becomes **Unknown**. Neither note tells you the price.

![Two notes support two different arrows. Removing the care note removes the glass requirement.](docs/images/graph-first-steps.svg)

**Try it without an account or a model.** Open [Memory → Try Memory](docs/MemoryFirstSteps.md), choose English or 한국어 and uncheck **Include the care note**. This exercise leaves your workspace untouched.

For your own tasks, open **Memory → Choose sources**. Select **Tasks** and include **Projects** for assigned tasks. Enable Memory and wait for indexing. Connections follows saved links without a model. For Meaning, [choose a local embedding model](docs/Mac.md#search-by-meaning). Cross-language search uses the optional Qwen3 download on Apple silicon. A similar passage may be [irrelevant when an answer is missing](docs/audits/mac-meaning.md).

## What agents can do

On Mac you can give an agent a job, decide what it sees, watch its progress and turn the useful parts of its answer into work. You can also give an outside coding assistant specific Daymark tools.

| Job | What the agent can do | Where you stay involved |
| --- | --- | --- |
| **Plan a project** | Break a task into steps, suggest dependencies and draft a project plan. | Review a [Planner run](docs/Agents.md) and pick the checklist steps to keep. |
| **Research a decision** | Compare selected notes, surface contradictions and draft a cited answer. | Choose the excerpts, check [original passages](docs/MemoryAnswers.md) and approve a separate review if needed. |
| **Write and revise** | Draft copy, rewrite a masked passage or suggest diary lines from moments you picked. | Compare changes in [Private drafts](docs/PrivateDrafts.md) or insert selected lines in [Diary](docs/Diary.md). |
| **Work as a team** | A planner and reviewer can tackle one task independently, each with different notes and instructions. | Preview each request, follow [worker status](docs/WorkerStatus.md), then compare answers side by side. |
| **Coordinate workers** | Participating local workers report progress and ask for decisions. | In [Questions](docs/Questions.md), answer a shared question once and see which workers collected the reply. |
| **Pick up tomorrow** | Use an approved [project briefing](docs/AgentMemory.md) or repeat a saved prompt on a [schedule](docs/Routines.md). | Choose the project, sources and destination. The agent routine template starts paused. Each run can cost money. |
| **Propose changes** | A connected client can draft a new project, move tasks and revise a note in one [proposal](docs/Proposals.md). | Inspect the changes together, keep the ones you want and apply them from the review screen. |

**Which photo should open the story?** The picture editor wants an empty terminal. The writer wants the ferry crossing first. Search both replies for *ferry*, select the lines worth keeping and optionally request a synthesis. Each original stays available.

![A Gemini CLI reviewer and writer disagree about the opening photograph. The comparison highlights ferry in both replies.](docs/images/agent-comparison.svg)

**Try a review offline.** Open **Proposals → Paste proposal → Try example → Check draft**. See how dropping a task changes what you can apply. The preview saves nothing.

**Daymark can call a model.** [Connect a local server, an API or a signed-in tool](#work-with-agents) such as Codex CLI, Claude Code or Gemini CLI. Preview what each agent will receive. Model calls can incur charges.

**Your coding assistant can also call Daymark.** With [MCP](docs/MCP.md), give it just the tools it needs. For instance, let it read your task list and schedule to suggest a gap for a review. **Read only** is the default. **Propose** lets it submit drafts. **Write** permits direct edits, such as booking the time or checking off a task, and can bypass review. A client may forward anything it can read to its provider.

[Explore team assignments, reusable instructions, and project briefings](DAYMARK.md#what-agents-can-do-in-daymark)

## Build your own module

**Start with the workspace you want.** Press **⇧⌘U** to browse modules, star favorites and open a page. Hide its widget or disable the module while keeping its records. Hold a widget title to rearrange and resize the dashboard.

**Anyone with the source can build a module.** A Mac module is Swift code compiled into Daymark. The shell supplies navigation, settings and dashboard placement. Your module brings a page, a widget and the rules they share.

| One widget | How it works |
| --- | --- |
| ![The People widget shows three people due](docs/images/people-due-widget.png) | **Who needs a reply today?** The [shared rule](Sources/DaymarkCore/PeopleReport.swift) counts people. Mina has two follow-ups and counts once. The [widget](Sources/Daymark/Modules/PeopleWidget.swift) shows **3 due**. Clicking it opens the [page](Sources/Daymark/Modules/PeoplePage.swift) filtered to those three people. The [CLI](Sources/DaymarkCLI/PeopleAPI.swift) uses the same rule. |

[Run this example and change its test](docs/Platform.md#trace-one-feature-before-building-your-own), then [register your own module](docs/Platform.md#register-the-feature). For a separate tool, use the [CLI or MCP server](#connect-another-client) without rebuilding the app.

## Try the new tools

| When you want to… | Start here |
| --- | --- |
| Find a task or note from a detail you remember | On Mac press **⌘K**, then **⌘Y** for [Meaning](docs/Mac.md#search-by-meaning). On iPhone and iPad, open Search and turn on [Meaning](Mobile/README.md#search-by-meaning). |
| Narrow a long list to two priorities | Open **Tasks → [Shortlist](docs/TaskShortlist.md)**. Compare tasks in pairs. Stop once both places are settled. |
| Capture a plan on the go | Tap the lightning bolt for [Quick add](Mobile/README.md#quick-add). Preview dates, estimates, tags and projects in English or Korean. Fix a keyboard layout mix-up before saving. |
| Fit new work around existing plans | Open [Find time](Mobile/README.md#find-time) in Planner on your phone or tablet. Review a proposed time before booking it. |
| Get reminders on the devices you choose | Set the task’s reminder time, then enable [task alerts](Mobile/Alerts.md) separately on each phone or tablet. |

![An English query about leaving luggage at a train station brings up a Korean note in the Mac search panel](docs/images/meaning-search.svg)

## Work across devices

| Platform | Start here | What you can do |
| --- | --- | --- |
| macOS 14+ | [Mac app](docs/Mac.md) | Use the full workspace, agents, Memory, global search and command-line tools. |
| iOS 17+ and iPadOS 17+ | [Universal Xcode project and illustrated guide](Mobile/README.md) | Plan tasks and projects, read and edit notes, track habits, keep a diary, focus and explore saved links. |
| All three | [Pair devices](docs/DeviceSync.md) | Exchange selected saved changes directly on one local network. Each side works offline and catches up when the apps reconnect. |

**Live sync is opt-in.** Start in **Settings → This Mac → Sync devices…**, **More → Sync devices** on iPhone or the **Sync devices** sidebar button on iPad. Keep the mobile app in the foreground. Tasks and projects start selected. Notes, habits and saved diary entries have separate switches. Timers, drafts, credentials, indexes and dashboard layouts stay local. See [measured delivery times](docs/DeviceSync.md#measured-delivery-time) and the [physical-device checklist](docs/DeviceSync.md#check-real-devices).

![Today on iPhone with numbered controls for planning, completing a task and starting a timer](docs/images/mobile/phone-dashboard.svg)

In a [simulator test](docs/DeviceSync.md#did-the-change-appear-on-both-screens), a Mac edit changed the same task on both screens without a manual refresh.

![The title changes from Order paper samples to Book studio visit on iPhone and iPad](docs/images/sync-visible.svg)

## Open the Mac app

The [Mac release](https://github.com/gunnerkim97/Daymark/releases/tag/v1.0.0) includes the app and its command-line tools. You can use the planner offline without installing Xcode or creating an account.

**First launch** — Daymark 1.0.0 uses an ad hoc signature. It lacks a Developer ID signature and Apple notarization. If macOS blocks the app, [read Apple’s guide to the alert](https://support.apple.com/en-us/102445). Only open a copy you trust. The release notes explain how to check the download against its SHA-256 checksum.

The first launch creates an empty workspace. Press **⇧⌘/** to open the [Daymark Guide](docs/Guide.md) and practice without saving changes. Choose **Try examples** to explore a photo essay project. Remove its records in **Settings → Data & tools**. If you edit the examples, removing them also removes those edits.

Try [ten minutes with a bilingual exhibition catalogue](docs/FirstProject.md). Catch a missing zero, check off a task and give tomorrow’s correction a place on the calendar. The included command-line rehearsal uses a disposable workspace.

## Plan one day

1. Press **⌘N** for [quick capture in English or Korean](docs/Capture.md) and type `Review the proof tomorrow 09:45 45m #print +Studio !!`. Check the preview card. **Return** adds the task. **⌘Return** opens its details. Choose **Keep original text** to preserve every word literally.
2. Press **⇧⌘L** to [review a pasted list](docs/Batch.md). You can also [copy from Apple Reminders](docs/Reminders.md) after checking each selection. In **Tasks**, [track progress on a board](docs/TaskBoard.md), open a task and add steps or [link prerequisites](docs/Dependencies.md). [Split a larger task](docs/TaskDivision.md) into sessions with their own times. The planned day reserves a place in your schedule. A separate deadline tells you when the work is due. Use **⇧⌘I** to [sort the inbox](docs/Triage.md) and **⇧⌘T** to turn a process into a reusable template.
3. [Find a time](docs/TimeOptions.md) for one task in its editor. Test an additional commitment in [Forecast](docs/Forecast.md) or use [What fits?](docs/WhatFits.md) to pick work for a free opening. Open [Planner](docs/Planner.md) and choose **Plan**. Adjust [working hours, breaks and exceptions](docs/WorkHours.md). Review the proposed blocks and any tasks that did not fit. Apply the plan or drag tasks to a time yourself. [Replan](docs/Reschedule.md) can move missed or overlapping blocks after a disruption. [Apple Calendar availability and .ics export](docs/Calendar.md) are optional.
4. Start [Focus](docs/Focus.md) from a task. Check off steps as you go, leave a note for the next session or start a break. The running clock appears in the menu bar. **⇧⌘0** keeps Mini Focus above other windows. At the end, open [Review](docs/Review.md) to compare the last seven days, check [estimated and recorded time](docs/TimeEstimates.md), record a reflection and choose unfinished work to carry forward.
5. Press **⌘K** to [search the workspace](docs/SearchPerformance.md) for a task, note, research question, routine, project or agent run. Use **⌘G** for [connections](docs/Mac.md#search-from-any-app) or **⌘Y** to search by meaning with an installed local model. Press **⌘J** for [actions on a result](docs/SearchActions.md). Use **⌘[** to go back. Other shortcuts are under **Help → Keyboard Shortcuts**.

Preview [repeating tasks](docs/Recurrence.md) before committing dates. Start a [Briefing](docs/Briefing.md) to pick three priorities, see which agents need your input and prepare a short update for the day.

Set [Before I start](docs/Before.md) to show a personal check or confirmed lesson on matching tasks in Focus or while preparing an agent request. Review the next week of checks without putting private instructions on the dashboard.

Use [Return windows](docs/ReturnWindows.md) to book a setup and a follow-up around an unattended job. Check when you need to get back and find work that fits in between.

Use [Days together](docs/DaysTogether.md) to find dates that fit several leave budgets, compare two possible breaks and review the work that would have to move.

Use [Plan B](docs/PlanB.md) to compare possible event times and reserve work you can safely start before the time is confirmed.

Use [Dispatch](docs/Dispatch.md) to fit a pickup and delivery around opening hours, estimate the effect of a delay and review the full outing in Planner.

Use [Decision updates](docs/DecisionUpdates.md) to check who heard an earlier decision, compare the wording and record replies.

Use [Diary](docs/Diary.md) to write about any date. Choose moments from work you finished, plans or earlier entries. Try a local question or review suggestions from a connected model before inserting a paragraph.

[Plan parallel work](docs/Capacity.md) before assigning a batch. Compare worker counts, see when jobs compete for memory and find the smallest allowance that meets a finish time. The offline example is in **Daymark-Capacity.html**.

Coordinate [File claims](docs/FileClaims.md) across cooperating workers. Check overlapping paths and review a handoff before a new owner takes over.

Answer [Questions](docs/Questions.md) from cooperating workers together. Select recipients, review the answer and track which clients collected it. Try a local example without connecting a model.

Review [Proposals](docs/Proposals.md) from an agent before changing tasks, projects or notes. Choose individual edits, inspect their dependencies and undo approved groups in History.

Combine multiple measures in [Goals](docs/Goals.md). Check a reading against the underlying work, record a change in outlook or draft the next task from a shortfall. Track [Habits](docs/Habits.md) with one-click check-ins, tagged task completions or Focus minutes. Select a date in the 13-week calendar to see what counted.

[People](docs/People.md) keeps personal check-ins, dated conversations and open promises together. Pick topics for a meeting agenda and bring selected actions back from Library.

[Bookmark a task](docs/Handoff.md) with your next step, a short note and the specific sources or worker runs you want to reopen. Search for **Pick up work** to resume.

Pin [saved task views](docs/TaskViews.md) such as short errands or upcoming deadlines to the sidebar. Each view updates with your work. In [Projects](docs/Projects.md), compare work across the week and attach milestones to tasks. A milestone can be complete while its linked task stays open. Use [Plan from outline](docs/ProjectPlans.md) to turn a list into a project with estimates and dependencies.

## Arrange the workspace

Save a [desk](docs/Desks.md) for a project. Pair a note, task or other starting point with a dashboard layout, local documents and websites. Review the selection each time you return.

A new dashboard has eight widgets. Open the layout menu to try **Everyday**, **At a glance**, **Weekly check-in** or **All widgets**. New modules appear in the chooser and leave saved arrangements intact.

Choose **Edit widgets** or hold a widget title to enter jiggle mode. Drag a card into a gap or onto another card to swap places. You can also use the keyboard, [resize cards](docs/WidgetSizes.md) or hide widgets. **Choose widgets** also offers up and down controls. Stack a module’s [two views](docs/WidgetStyles.md) or place them separately. [Pin a task, saved view, project, note or research question](docs/Pins.md) to follow a live record. The layout menu saves arrangements by name. Switching layouts leaves module switches alone.

Click the Daymark symbol or press **⇧⌘U** to [browse modules](docs/Mac.md#find-a-module). Search by purpose, star your favorites and put them in the order you use them.

**Settings → Modules** explains each feature and controls its navigation and dashboard visibility. Turning a module off preserves its records. Other modules and authorized tools can still use shared records. Turn off **Routines** to stop future scheduled checks. Use **Appearance** for system, light or dark colors and automatic, sidebar or horizontal navigation. [This Mac](docs/Mac.md) contains the global capture shortcut, optional Today menu, agent activity indicator, login and background options. The packaged app supports selected text from other apps and local links to records.

For bilingual Memory search, choose [Qwen3 on this Mac](docs/Embeddings.md#use-qwen3-on-this-mac) on Apple silicon in a package with the optional helper. The 639 MB model requires a separate download or verified file import. Inference works offline.

## Keep the evidence with the work

- [Library](docs/Library.md) links notes by ID or a unique `[[title]]`. [Review unresolved links](docs/LinkReview.md) and preview exactly where the reference will go. Explore incoming and outgoing links and suggestions from shared tags. Keep a [decision log](docs/Decisions.md) with evidence, review dates and prior versions. Import a Markdown collection or export notes for another editor.
- [Prepare a timed agenda](docs/MeetingPrep.md) from a question, open tasks and selected readings. [Meeting notes](docs/Meetings.md) keep decisions, owners and due dates together. Review the follow-ups and choose which to turn into tasks or link to existing work.
- [Research](docs/Research.md) keeps a question, source list and verbatim highlights together. Import selected PDF pages, paste material, fetch an article or search Crossref. [Review citations](docs/Citations.md) against their saved sources. Each answer is a new Library note with a reference list.
- [Routines](docs/Routines.md) can create a morning plan or evening review, collect feed items and GitHub stars, or run an approved model prompt. Review scheduled articles and repositories in the [Reading list](docs/ReadingQueue.md). The optional background helper only runs non-model jobs. Model schedules require the app to be open.

[Compare bilingual figures](docs/BilingualFigures.md) to check Korean and English quantities, catch swapped figures and correct one occurrence without changing the rest.

[Check the brief](docs/BriefReview.md) against exact passages, track changes across revisions and review extra promises before delivery.

Draft [manuscripts](docs/Writing.md) beside exact Library passages in Writing room. Compare versions, review a suggested rewrite and compile Markdown with a bibliography.

Build source-backed study cards in [Rehearsal](docs/Rehearsal.md). Practice with answers hidden and revisit the exact passage if the source changes.

[Workshop](docs/Workshop.md) turns batches of meeting actions and checklists into tasks. Route by note tag, review exceptions and undo an approved batch together.

Use [Transforms](docs/Transforms.md) to turn a pasted table into labels. Show one example, choose between matching rules and turn the results into tasks or a reusable column.

In [Table Lab](docs/TableLab.md), plot a CSV, select the rows behind a bar, compare revisions and pin a finding to the dashboard. Share individual summaries with tools when useful.

Use [Listening](docs/Listening.md) to revisit a recording by time or caption. Loop a passage, attach a task or save a quote in Research with a link back to its exact interval.

Use [Proofs](docs/Proofs.md) to pin an issue to a screenshot, create a task, compare revised crops and verify a fix. Preview a text-only request for an agent with the exact coordinates.

[Run of show](docs/RunOfShow.md) times live events and rehearsals. Protect fixed starts, review cuts and carry measured cue lengths into the next performance.

In [Canvas](docs/Canvas.md), start from a project or an empty board. Move live cards, draw and label connections, keep named versions and exchange JSON Canvas files.

The [workspace map](docs/WorkspaceMap.md) traces the links between projects, tasks, decisions, research, agents and routines. Use [Recall](docs/Recall.md) to find and verify exact passages across notes. Follow [Note paths](docs/MemoryPaths.md) between two ideas in Library. Review each connection before including those notes in an agent request.

## Pick up a project again

Take [a checklist on paper](docs/PaperReturn.md), then review the scanned boxes beside your tasks. Pick a completion time for each group of marks and check the next dates for repeating tasks.

Use [Watchlist](docs/Watchlist.md) to compare versions of a brief or Library note, follow affected citations and turn a change into a task. Only copies you select are saved.

[Memory](docs/Memory.md) is an optional local index of the sources you choose. Try a [temporary exhibition](docs/Memory.md#try-a-temporary-example) in English or Korean to see how a source or review decision changes the next agent briefing. Start with your own statements or select existing projects, tasks, notes and other records. Review original quotes, resolve conflicts and follow a change through time. Diary entries and agent runs require individual approval. To extract additional claims, [review a small set of passages with a model](docs/MemoryExtraction.md). You can [manage saved copies](docs/Memory.md#remove-a-saved-copy) with indexing off.

Read [Your first look at Memory](docs/MemoryFirstSteps.md) in English or Korean. [Compare two Memory exports](docs/Changes.md) to see the decisions and citations that changed.

[Ask Memory](docs/MemoryAnswers.md) checks a draft against selected passages, then lets you approve a separate review. Compare direct support, inferences, missing details and disputes. In a [fresh 40-question English and Korean trial](docs/audits/answer-field-trial.md), 9 of 20 answerable questions received fully supported answers and five were withheld. Check the original passages. The [earlier results](docs/MemoryAnswerEvaluation.md) and [follow-up plan](docs/audits/evidence-next.md) explain what still needs work.

Use [Atlas](docs/MemoryAtlas.md) to separate sourced links from semantic neighbors. [Topics](docs/MemoryTopics.md) maps up to 160 indexed passages and lets you compare two sources against their original similarity score. [Search by example](docs/MemoryExamples.md) can favor one passage and reduce matches with another. [Find a path](docs/Memory.md#follow-a-connection) traces original claims between two names. [Agent briefings](docs/AgentMemory.md) let you choose the projects, destinations and evidence that can travel into future runs. Choose [an embedding model](docs/Embeddings.md) for meaning-based retrieval, or use text and graph search offline. A [Memory-only tool connection](docs/MemoryTools.md) can restrict workers to one project. Three [optional agent skills](docs/AgentSkills.md) cover project handoffs, daily reviews and worker progress. See [bilingual and scale measurements](docs/MemoryEvaluation.md) for the tested model choices and limitations.

## Work with agents

![An example answer with a status, duration, numbered plan, quotation and comparison table](docs/images/answer.png)

Connect a local server such as **llama.cpp**, **oMLX**, **LM Studio** or **Ollama**. You can also use **OpenAI**, **Anthropic**, **Gemini API** or an OpenAI-compatible provider. For a signed-in coding tool, choose **Codex CLI**, **Claude Code**, **Gemini CLI** or **Antigravity CLI**. Google connections offer editable Neon, Carbon, Hydrogen and Argon model presets. Availability depends on the installed client, account and provider.

Open **Agents → Connections** to get started. You can also follow [terminal sessions](docs/AgentHooks.md) with optional project hooks. Use [Playbooks](docs/Playbooks.md) to fill in reusable instructions, select the task and notes to include and preview the request. Each run has its own status, short summary, original request, [formatted answer](docs/Reading.md) and reported usage. A completed answer can become a Library note, a draft task, selected checklist steps or an editable project plan. The **Usage** tab reports Daymark activity and supplied external measurements. Use [Session files](docs/UsageImport.md) to compare token counts from selected Codex CLI, Claude Code and Gemini CLI files separately. Provider-wide quotas and billing remain with the provider.

Create [Reading packs](docs/ReadingPacks.md) of reviewed excerpts for a dedicated three-tool MCP reader. Follow a returned citation and compare it with the current passage.

Use [Private drafts](docs/PrivateDrafts.md) to mask selected details before a rewrite. Check the exact request, compare each change and restore the details locally. Try the offline example without a connection.

[Waiting on whom?](docs/Waiting.md) finds a group stuck waiting on each other. Test an alternative, invite a one-use update and trace which receipts depend on a changed delivery.

Use [Blind trials](docs/Trials.md) to check a prompt or model change across repeated cases. Grade pasted replies or completed runs, then reveal which checks improved or regressed.

Compare recorded run times, incomplete usage and failures in [Connection history](docs/ConnectionHistory.md).

Read [connection setup and external reporting](docs/Agents.md) before using a real account. Models can incur charges. The local workspace stores prompts and results. API keys are stored separately in Keychain. Signed-in coding tools use their own account configuration.

Open [Status](docs/WorkerStatus.md) for separate worker cards and optional model summaries. Explore [conversation branches](docs/Threads.md) and review the history before continuing a thread.

Set up [a team](docs/Teams.md) to compare answers to a question or give each member a different part of a task. Open a run for its individual progress updates. [Compare answer passages](docs/Comparison.md), highlight a phrase across replies and review a separate synthesis. In [Usage → Insights](docs/Usage.md), separate coding plans from API and local usage, compare equal periods and set a personal target.

### Connect another client

The app bundles a command-line tool. Choose [MCP presets or individual tools](docs/MCP.md) in **Settings → Data & tools**. Copy a Planner, Research, Monitor or Memory configuration for a client such as Gemini CLI, or inspect the workspace in Terminal.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
"$DM" --help
"$DM" workspace today
"$DM" task list --status open --limit 10
"$DM" graph context --query "studio" --characters 1800
```

The [MCP server](docs/CLI.md) uses standard input and output. Default access is read-only. Add `--propose` to permit draft submissions. Add `--write` to permit record changes, then `--allow-models` to explicitly allow model calls. A read-only client can still read private content. Connect clients you trust. Daymark opens no listening port for MCP.

## Keep a copy

The [local transfer](docs/AccountHandoff.md) includes **Daymark-Tour.html**, a [bilingual guide](docs/OfflineGuide.md) with 92 native previews. Use the [keyboard guide](docs/Keyboard.md) for menu paths and shortcuts. [Daymark Delivery](docs/Delivery.md) can check the files after a move to another Mac.

Try [Memory replay](docs/MemoryReplay.md) before adding your own records. Compare two languages and inspect the actual rankings behind 20 examples in **Daymark-Memory-Replay.html**. The recorded lessons run offline.

[Changing accounts or moving to a new Mac](docs/AccountHandoff.md) covers installation, account access and continuing from the local Git bundle. If your workspace is empty, you can skip the personal data transfer.

The workspace is stored at `~/Library/Application Support/Daymark/Daymark.sqlite`. Use **Settings → Data & tools → Save backup** for a consistent SQLite copy. [Verify a backup](docs/Backups.md), compare checksums or see which records have changed since you saved it. Use [Workspace JSON, Tasks CSV or selective recovery](docs/Portability.md) to move content or recover missing records. A portable export contains a subset of the complete workspace. Backups and exports are readable files. Keep them private and outside your source repository.

A client that needs several read tools can [discover their schemas on demand](docs/MCP.md#ask-for-schemas-as-needed). [Local token counts](docs/MCPTokenCounts.md) compare the trade-offs against fixed tool lists.

## Build from source

Use a Mac with Swift 6, the macOS SDK, Rust 1.89 or later, Cargo and Python 3.9 or later for the checks. The first build needs the locked Rust dependencies in your local cache or a network connection. Source archives omit toolchain and model caches. The [memory library](docs/MemoryEngine.md) is built from the locked Rust dependencies and bundled with Daymark. End users need no Rust installation. For a universal release with rustup, install both standard libraries with `rustup target add aarch64-apple-darwin x86_64-apple-darwin`. From a fresh directory, clone the project and build it on your Mac.

```sh
git clone https://github.com/gunnerkim97/Daymark.git
cd Daymark
make build
make check
make package
```

To include the optional Apple silicon embedding helper, run `DAYMARK_QWEN=1 make package`. This downloads a pinned llama.cpp build and headers. [Build details and notices](docs/research/local-qwen.md) explain how to reuse verified files offline.

Packaging produces `dist/Daymark.app`, a universal disk image and a SHA-256 checksum. `ARCHS=arm64 make package` builds for Apple silicon only. For Developer ID distribution, set `DAYMARK_SIGN_IDENTITY` to your signing identity and `DAYMARK_NOTARY_PROFILE` to a configured notarytool profile. The default local build never submits a file to Apple.

Run `scripts/check-package.sh` for a trusted disk image from this source tree. It verifies the checksum, signatures and architectures, mounts the image read-only and exercises the bundled CLI, memory engine and MCP server in a temporary workspace. Set `DAYMARK_QWEN=1` to require the helper or `ARCHS=arm64` to check an Apple silicon build. The script does not open the desktop app. [Verify local Qwen retrieval](docs/PackagedQwen.md) separately with an existing copy of the model.

For development, `scripts/debug-app.sh` builds an isolated app. Use `scripts/preview.sh` for offscreen native renders and `DAYMARK_DATABASE` to supply a separate SQLite path to the CLI. The [contributor guide](AGENTS.md) and [module contract](docs/Platform.md) cover adding a page and widget, testing routes, accessibility and persistence. The included macOS workflow builds on push or pull request and retains the disk image as a workflow artifact.

Research notes cover [interaction design](docs/research/design.md), [memory retrieval](docs/research/memory.md), [provider integration](docs/research/agents.md) and [recurring work](docs/research/workflows.md). The [audit folder](docs/audits) records review findings by iteration.

## License

Daymark is available under the [MIT License](LICENSE). You can use, modify and distribute it, including commercially. Keep the copyright and permission notices with copies or substantial portions of the software.

Third-party components and optional model weights have their own terms. See the [Rust dependency notices](MemoryEngine/THIRD_PARTY.txt) and [embedding software and model notices](docs/research/embeddings.md#software-notices-and-provenance).
