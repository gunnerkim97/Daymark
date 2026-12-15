# Daymark

Daymark is an [open-source](LICENSE), modular planner for Mac, iPhone and iPad. On Mac you can [search by meaning](#find-related-work), [trace a decision through a knowledge graph](#how-memory-works) and [work with a team of agents](#what-agents-can-do-in-daymark). Choose the tools you want or [build a new module](#contribute-a-module) from the same source. Everyday planning works offline on all three devices.

Imagine the print order says **초판 2만 5천 부** and the English proof says **2,500 copies**. Daymark can help you catch the missing zero, put the correction on tomorrow’s calendar and save the exact line that explains why you changed it. When you return to the project, the order and the task are still linked.

[한국어로 시작하기](docs/StartHere.ko.md) · [Try the example](#your-first-project) · [Check requirements](#requirements-and-recommended-setup) · [Build from source](#build-from-source) · [Explore all modules](README.md) · [See 46 annotated screens](docs/VisualTour.md)

![Dark dashboard with a task board, calendar, model usage, decisions, reading list and time estimates](docs/images/widget-styles-dark.png)

*Example workspace in dark mode with horizontal navigation. The activity and usage figures are sample data.*

## Find related work

On Mac, press **⌘K** and search a task’s title, notes, checklist steps or **#tags**. Text search works with Memory off. You can also use the magnifying glass in the **Today** menu or set a shortcut in **Settings → This Mac → Search Daymark from any app**.

In this example, the camera task appears because the field guide depends on it. Connections use records you’ve authorized in a current local Memory index.

![An Orchard search finds direct matches and a prerequisite whose title contains no mention of the orchard](docs/images/quick-find.svg)

| In Mac search | How it works |
| --- | --- |
| Type a title, passage or tag | Direct matches come first. Linked rows show how another record led to them. |
| **⌘G** Connections | Follow saved relationships, such as a prerequisite. |
| **⌘Y** Meaning | Describe what you remember. Search compares the phrase with local indexed passages as you type. |
| **Return** or **⌘J** | Open the highlighted record or see actions for it. |

To [find tasks by meaning](docs/Mac.md#search-by-meaning), open **Memory → Choose sources**. Select **Tasks** and include **Projects** for tasks assigned to a project. Choose a [local model](docs/Embeddings.md) under **Embeddings**, click **Enable memory** and let indexing finish. Press **⌘K**, then **⌘Y**, and describe what you remember. Your query stays on this Mac and leaves no search receipt.

Apple English and Apple Korean each cover one language. The example below uses **Qwen3 on this Mac** to find a Korean note with an English query. This requires Apple silicon, a build with the Qwen helper and a separate model installation.

![An English question about leaving luggage at a station finds a Korean note about storing a suitcase](docs/images/meaning-search.svg)

What if the title says only **Visit the district office**? In the [native search test](docs/PackagedQwen.md#check-the-native-search-window), typing a Korean phrase about renewing a passport found this English task from its notes. Pressing Return opened that task for review.

![A Korean search for a passport renewal matches a detail in the notes of an English task](docs/images/meaning-task.svg)

In the [Mac search study](docs/audits/mac-meaning.md), local Qwen3 placed the intended note first for **82 of 96 queries** and among the first four for **94 of 96**. After the target notes were removed, all 16 follow-up searches suggested other notes. **Similar** tells you what to read next. It cannot establish that a fact is present.

On [iPhone and iPad](Mobile/README.md#search-by-meaning), tap **Search tasks, notes and links** in Today, select **Tasks** and turn on **Meaning**. Describe the task in the same language as its text. An installed Apple model compares excerpts from up to 40 recent tasks. The [English and Korean retrieval test](docs/audits/mobile-meaning.md) shows where this approach worked on a Mac and where it missed.

## How Memory works

Imagine two notes pinned side by side. One says the Riverside exhibition features a cyanotype, a kind of photographic print. The other says a cyanotype needs UV glass. A line from the exhibition to the print and another from the print to the glass let you answer a question neither note answers alone. **Which glass should I order for Riverside?**

A **knowledge graph** is that collection of things and labeled connections. Each arrow in this example has a sentence behind it. Open **Memory → Try Memory** and uncheck **Include the care note**. You still know which print is on show. The glass becomes **Unknown**. Try the [offline lesson](docs/MemoryFirstSteps.md) in English or Korean without saving anything.

A link records a relationship. A semantic match only suggests that two passages have a similar meaning. [Atlas](docs/MemoryAtlas.md) lets you inspect the difference and open the source.

![Two source notes link the Riverside exhibition to a cyanotype and then to UV glass](docs/images/graph-first-steps.svg)

For your own project, enable Memory and choose which sources it may index. Diary entries and agent runs require individual approval. Inspect a result’s original passage, date and review state. When sources disagree, you can compare both accounts.

**A relevant passage can leave a question unanswered.** A note about whether a radio show needs an audience tells you nothing about who hosts it. The [bilingual replay](docs/MemoryReplay.md) shows how two searches can find that same passage.

In [Ask Memory](docs/MemoryAnswers.md), select excerpts and approve a draft request. Daymark checks the quotes locally. If any claims remain, choose a reviewer and preview a second request containing the draft, question and passages. Each request needs separate approval and may incur a charge. Open the original sources to check a conclusion yourself.

![Ask Memory flags conflicting room assignments and offers both original passages](docs/images/review-dispute.svg)

On [40 fresh questions](docs/audits/answer-field-trial.md), Ask Memory fully answered 5 of 10 answerable English questions and 4 of 10 answerable Korean questions. It withheld two answers in English and three in Korean, including two correct drafts overall. Where the sources lacked the answer, three of 12 responses safely withheld a claim. The [new validation checks](docs/audits/evidence-next.md) improved results on familiar questions and left all 40 fresh decisions unchanged. Inspect the sources even after approval.

### Architecture

SQLite keeps the original pages. Rust builds a searchable index, like the one at the back of a book. A local embedding model can also turn a phrase into numbers so the index can find similar wording. Daymark goes back to the current page and checks your permissions before showing the result.

```mermaid
flowchart TD
    Mac["SwiftUI and AppKit"] --> Core["DaymarkCore"]
    Tools["daymarkctl and MCP"] --> Core
    Core <--> Workspace["Mac SQLite workspace"]
    Workspace <--> Sync["Paired devices · enabled categories"]
    Phone["iPhone SQLite workspace"] <--> Sync
    Tablet["iPad SQLite workspace"] <--> Sync
    Core -->|Approved material| Catalog["Memory evidence catalog"]
    Catalog -->|Searchable relationships| Rust["Rust index"]
    Core -->|Search via C interface| Rust
    Rust -->|Candidate IDs| Core
    Core -->|Check source, revision and access| Result["Results and cited briefings"]
```

[DaymarkCore](Sources/DaymarkCore/) gives the desktop app and command-line tools the same data model. SQLite holds the original records and access decisions. A separate catalog tracks derived evidence, vectors and briefing receipts. The [Rust engine](docs/MemoryEngine.md) searches a rebuildable, memory-mapped index using word matches, graph traversal and optional vector similarity. Swift checks returned candidates against current permissions and source revisions.

The [evaluation notes](docs/MemoryAcceptance.md) cover search quality. The [English and Korean answer study](docs/MemoryAnswerEvaluation.md) measures correct answers, unsupported claims, missing answers and false refusals. The million-record and million-vector tests ran separately. Neither establishes performance for a fully embedded million-record archive.

## What agents can do in Daymark

A connection lets Daymark send work to a model. A team lets you assign different roles to separate agents. A tool connection lets an outside assistant work with parts of your workspace. You can use each independently.

### Make a plan, critique it and keep the good parts

1. **Assign work.** In [Agents → Team](docs/Teams.md), set up a planner and a reviewer. Open a task, choose **Delegate to team** and ask for a plan to get the first proof to the printer by Thursday. Give the planner the budget note and the reviewer the printer’s requirements.
2. **Check each request.** Choose **Review requests** and expand **Full message**. Each member gets a separate model request. Check the destination, attachments and potential cost before sending.
3. **Follow progress.** [Status](docs/WorkerStatus.md) shows what each worker reported, who needs your input and which runs finished. Inspect the full prompt, answer and available usage. [File claims](docs/FileClaims.md) flag overlapping edits between participating workers.
4. **Compare.** Search [two to four completed replies](docs/Comparison.md) for a phrase, check the originals and choose passages. Comparing is local. A synthesis is another model request. Use **Save as** on a completed run to keep a note, draft a task or review checklist steps.

![Two editors give different advice on which photo to put first. Their separate answers remain available during synthesis.](docs/images/agent-comparison.svg)

### More ways to use agents

| Purpose | How it works |
| --- | --- |
| Start with yesterday’s decisions | [Project memory](docs/AgentMemory.md) can prepare a briefing from permitted sources. Review the passages and leave any out before sending. |
| Repeat a review | Save reusable instructions in a [playbook](docs/Playbooks.md). For a scheduled prompt, configure a [routine](docs/Routines.md) with a connection and optional task. Keep the Mac app open. Each invocation can incur charges. |
| Write or research | Compare supplied sources, [mask details before rewriting](docs/PrivateDrafts.md), or review [diary suggestions](docs/Diary.md) based on selected moments. |
| Check whether a change helped | In [Blind trials](docs/Trials.md), grade replies against the same cases before revealing which model produced each one. |

### Coordinate workers and review changes

**Try it without a model.** Open [Questions → Try an example](docs/Questions.md), review **Finished page size**, select **Layout** and **Cover**, then choose **A5 → Review reply → Save reply for 2 → Simulate collection**. Two workers collect the answer. The others keep waiting. Real workers must opt in and collect replies themselves.

![A separate example queue groups questions by the decision each worker needs](docs/images/visual-tour/questions.svg)

An outside client can also submit [proposals](docs/Proposals.md) for projects, tasks and notes. In **Proposals → Paste proposal → Try example**, check the draft and inspect its dependencies. With proposal access, the client submits a draft and you decide which changes to apply. Direct write access lets a client edit records without this review.

## Connect a model or coding tool

| Goal | Options |
| --- | --- |
| Search by meaning | [Quick Search](docs/Mac.md#search-by-meaning) supports Apple English, Apple Korean and local Qwen3. **Memory → Search** also supports a [compatible server](docs/Embeddings.md). Word and graph search work with embeddings off. |
| Generate an answer or review a draft | In [Agents → Connections](docs/Agents.md), choose a local server such as llama.cpp, oMLX, LM Studio or Ollama, or configure OpenAI, Anthropic, Gemini API or a compatible endpoint. |
| Use a signed-in coding tool | Configure Codex CLI, Claude Code, Gemini CLI or Antigravity CLI separately. Available models and costs depend on the client and account. |
| Give a client selected Daymark tools | In **Settings → Data & tools → Agent access**, choose an [MCP preset](docs/MCP.md) and narrow the tool list. [Memory access](docs/MemoryTools.md) also requires an explicit source scope. |

For example, a planning assistant with access to the task list and the day’s plan can use that information to recommend an opening. A research assistant can look up Library passages and citations. A monitoring client can report which workers need attention. The [tool presets](docs/MCP.md#what-each-preset-can-reach) show what each can read and what additional write permissions allow.

The embedding helper finds passages. Generating prose requires a separate model connection. The [Model Context Protocol server](docs/CLI.md) uses standard input and output and defaults to read-only access. A client can forward anything it reads to its own provider. Choose the smallest useful tool list and check the destination. Module visibility and tool permissions are separate controls.

With Daymark in Applications, preview just the briefing and evidence tools. This lists tool names, descriptions and access levels without opening your workspace or launching a client.

```sh
DM="/Applications/Daymark.app/Contents/MacOS/daymarkctl"
"$DM" mcp --preset memory \
  --tools daymark_memory_session_start,daymark_memory_evidence --list-tools
```

## Make the workspace yours

The Dashboard starts with eight widgets. **Settings → Modules** lets you choose among 44 optional modules. Hiding a widget leaves its page available. Switching off a module preserves its records. Press and hold a widget title to enter jiggle mode, then drag a card to the grid. [Resize cards](docs/WidgetSizes.md), put [two views of one module](docs/WidgetStyles.md) side by side, or save a layout for a particular project.

**Build on the same parts.** The [People walkthrough](docs/Platform.md#trace-one-feature-before-building-your-own) follows one number from a dashboard widget into its filtered page. It shows how a developer can reuse the same rule in a SwiftUI screen, the command-line tool and tests. New Mac modules are compiled into the app. External tools can use the [CLI or MCP](docs/CLI.md) independently.

| When you need to… | Start here |
| --- | --- |
| Decide what to do before an uncertain call | [Plan B](docs/PlanB.md) compares possible start times. [Return windows](docs/ReturnWindows.md) reserves setup and follow-up visits around an unattended job. |
| Find out why a decision changed | [Library](docs/Library.md) links notes and tasks. [Watchlist](docs/Watchlist.md) flags references affected by a revision. |
| Check a draft before delivery | [Check the brief](docs/BriefReview.md) connects each requirement to a passage. [Proofs](docs/Proofs.md) tracks corrections to a selected screenshot area. |
| Keep a promise or build a habit | [People](docs/People.md) keeps dated conversations and commitments together. [Habits](docs/Habits.md) can count completed tasks and Focus minutes. |
| Coordinate several agents | [Status](docs/WorkerStatus.md) separates worker updates. [File claims](docs/FileClaims.md) flags overlapping edits. [Proposals](docs/Proposals.md) lets you review a group of changes before applying it. |

![The dashboard in edit mode, with a target position, movable cards and an empty cell](docs/images/arrange-guide.svg)

## Carry a project between devices

On your Mac, schedule a walk and link the task to a note. Open **Today** on your phone to check off the walk. On iPad, follow the project’s links to see the other assignments. With [device sync](docs/DeviceSync.md) enabled, each app saves a local copy and exchanges changes while devices are reachable.

| Mac | iPhone | iPad |
| --- | --- | --- |
| **Settings → This Mac → Sync devices…** | **More → Sync devices** | **Sync devices** at the foot of the sidebar |
| Create a private group and copy the invitation. | Select categories, paste the invitation and join. | Join the same group. Verify the short group ID on each device. |

![The tablet sidebar, compact cards and sync button in a native iPad example](docs/images/mobile/pad-dashboard.svg)

Only pair devices you trust. Keep the invitation private. Tasks, schedule and projects start selected. Turn on notes, habits or saved diary entries on both sides to share them. Open Daymark on the same local network for live updates. Keep mobile apps in the foreground. Offline changes catch up on reconnect, including deletions. You can compare conflicting versions before choosing one.

**How fast is sync?** In [four local trials](docs/DeviceSync.md#measured-delivery-time), the phone and tablet simulator apps confirmed all 120 saved task changes. The median time to confirmation from both databases was 293.5 ms. Physical Wi-Fi and the time to redraw each screen remain unmeasured.

In a [separate screen check](docs/DeviceSync.md#did-the-change-appear-on-both-screens), a Mac test process renamed one task while both mobile apps were open. The two lists updated without a manual refresh.

![Real simulator task rows before and after a Mac rename, on iPhone and iPad](docs/images/sync-visible.svg)

See the [illustrated iPhone and iPad guide](Mobile/README.md) for the supported tools, signing and simulator instructions. Focus sessions, draft text, private keys, model runs and widget layouts stay on the device that created them. Mobile search follows saved links and can suggest similar recent records using an installed Apple language model. The full Rust Memory index and agent tools run on Mac.

### Turn a line of text into a plan

On iPhone or iPad, open **Quick add** from the lightning bolt. Try an English or Korean sentence and check the preview. An optional keyboard correction can recover a word typed with the wrong layout. Review the date, estimate and project, then save.

![An iPhone previews a Korean Quick add draft with parsed schedule details](docs/images/mobile/phone-quick-add.svg)

Open **Planner → Find time** and choose an open task. Compare options, review one and book it. Set a reminder and turn on [task alerts](Mobile/Alerts.md) only on devices that should notify you.

![An iPhone shows openings in Planner for a selected task](docs/images/mobile/phone-find-time.svg)

### Choose between two tasks

Open **Tasks → Shortlist** on any device. Pick up to 16 ready tasks and say how many you want to keep. Choose between two cards at a time or skip a comparison. Daymark uses the choices to work out which tasks have a guaranteed place. You can stop before every task has a rank.

![Two task cards compare a cover caption with a Korean task about pear blossoms. The map already has a place.](docs/images/task-shortlist.svg)

On Mac, **Select tasks** highlights the result for a bulk edit. On iPad or iPhone, open a confirmed task for review. [Your comparisons](docs/TaskShortlist.md) stay in the sheet. Only later edits to tasks can sync.

## Requirements and recommended setup

**iPhone and iPad** require iOS 17 or iPadOS 17 and a signed build of the [Xcode project](Mobile/Daymark.xcodeproj). Use full Xcode 16 or newer with the iOS SDK to build from the checkout. Personal device installation requires a signing team and an available bundle identifier. The project includes no signing credentials.

**Mac** requires **macOS 14 Sonoma or later** and a build for your processor. A universal package includes Apple silicon and Intel executables. Runtime checks so far cover Apple silicon. The Intel binaries received static checks only. The optional Qwen3 embedding helper requires Apple silicon.

The packaged app includes its Rust engine and `daymarkctl`. You can use the core workspace without developer tools, a Daymark account, a subscription or an internet connection.

| Workload | Suggested setup | What to budget for |
| --- | --- | --- |
| Tasks, planning and notes | A compatible Mac with an SSD. For a new setup, Apple silicon and 16 GB of memory are a practical starting point. | Allow a few GB free for the app, working files and backups. The December 15 universal build with the helper occupied about 405 MiB before personal data. |
| English and Korean semantic search | Apple silicon with 16 GB of memory and a helper-enabled build for local Qwen3 | The optional model is about 639 MB. Allow at least 1.3 GB free during installation, plus capacity for the index. |
| Large archives or a separate local chat model | Consider 24–32 GB or more if running a model alongside other apps. | Size the machine for your chosen model, context length and concurrent requests. Keep spare disk space for rebuilding indexes and making backups. |

These are planning suggestions. The project has no established minimum RAM figure. On an M1 Pro with 16 GB, a [local embedding test](docs/research/local-qwen.md) measured about 831 MiB peak resident memory for a short-input run. A separate [100,000-record study](docs/MemoryEvaluation.md#per-project-totals-and-larger-workspaces) used about 820 MB for the catalog and 86 MB for the Rust index with embeddings off. Those measurements cover specific workloads. Media, model storage and the rest of the desktop app have their own costs.

## Get started

[Download Daymark 1.0.0 for Mac](https://github.com/gunnerkim97/Daymark/releases/download/v1.0.0/Daymark-1.0.0.dmg), open the DMG and drag **Daymark** into **Applications**. The [release notes](https://github.com/gunnerkim97/Daymark/releases/tag/v1.0.0) include the SHA-256 checksum and verification instructions.

This build uses an ad hoc signature and lacks Apple notarization. If macOS blocks the app, [check Apple’s guidance](https://support.apple.com/en-us/102445). Only open a copy you trust. You can also [build from source](#build-from-source) on your Mac.

**With an empty workspace**, press **⇧⌘/** to open the [Daymark Guide](docs/Guide.md). Its examples let you practice without saving anything. **⇧⌘U** opens Browse Modules. **⌘K** searches your records and commands.

### Your first project

This exercise saves work on your Mac. For a disposable version, try the [command-line rehearsal](#build-from-source).

1. Press **⌘N** and enter `초판 부수 확인 오늘 15m +강변전시 #인쇄`. Check the proposed day, duration and project before adding the task.
2. Capture `Send the corrected proof tomorrow 30m +강변전시 #print`. Both tasks now belong to the same project.
3. Open **Bilingual figures → Try print order → Compare**. In **Count units…**, choose **부 = copies** and apply the units. Choose **Review first**. The draft is short by **22,500 copies**. Use **Edit figure…** to change `2,500` to `25,000`, then **Replace and recheck**. When the first printing shows **Same quantity**, choose **Confirm pair → Save**. Mark the first task complete after checking the correction.
4. Open tomorrow in **Planner**. Schedule the second task at 10:00. In **Diary**, save a note about today’s correction. Move forward one day to see the proof under **Planned** and today’s note under **Looking back**.

Follow the [full walkthrough in English and Korean](docs/FirstProject.md) to link the correction to the original order. The interface uses English labels. Korean input, bilingual comparisons and selected Korean guides are available.

## Protect and move your work

- The default workspace is `~/Library/Application Support/Daymark/Daymark.sqlite`. Ordinary agent runs store prompts and results locally. Ask Memory keeps run details and usage without storing the question or reply in the run history. API keys live in Keychain. Coding clients manage their own sign-ins.
- Calendar and Reminders access are optional. [Calendar](docs/Calendar.md) can reserve busy time in the desktop planner. [Reminders](docs/Reminders.md) copies selected items into Daymark. Network features such as feed checks and external model calls send requests to their configured destinations.
- In **Settings → Data & tools → Backup & transfer**, choose **Save backup…** for a SQLite copy of current workspace records. Save any alternate sync edits you need first. Backups omit device-specific sync state and unresolved alternatives. Use [Workspace JSON](docs/Portability.md) for selected categories or Tasks CSV for a spreadsheet. Keep [backups](docs/Backups.md), exports and index files private. They can contain readable text. Keep original media and credentials separately.

## Build from source

Use a Mac with Xcode or Command Line Tools providing **Swift 6** and the macOS SDK, **Rust 1.89+** with Cargo, and **Python 3.9+** for checks. The [Swift package](Package.swift) uses Swift 5 language mode. Cargo needs the [locked dependencies](MemoryEngine/Cargo.lock) cached locally or network access on the first build.

From the repository root, build both languages and run the disposable exhibition rehearsal.

```sh
make build
python3 -B scripts/first-project.py --cli .build/debug/daymarkctl
```

Look for **1 of 2 complete**, tomorrow’s 10:00–10:30 block and a link back to the Korean order. The script removes its test workspace on exit. To try the GUI with a separate development database, run `scripts/debug-app.sh`. That database persists in `.audit/desktop-session/` across launches.

### Test and package

Use `scripts/check-device-sync.sh` with full Xcode for isolated sync checks. The [mobile checks](Mobile/README.md#verification) also exercise the installed app on iPhone and iPad simulators.

```sh
make check
scripts/check-ui.sh
scripts/check-quick-search.sh
scripts/check-memory-answers.sh
scripts/check-changes.sh
scripts/check-delivery.sh
```

`make check` covers Rust, the Swift core, CLI and MCP. The native interface checks require a logged-in desktop session. To exercise live cross-language search with synthetic notes, see [the local model test](docs/PackagedQwen.md#check-the-native-search-window). For your own CLI experiments, set `DAYMARK_DATABASE` to a fresh absolute path in a temporary directory first.

To build and check a universal disk image using rustup, install both Rust target libraries.

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin
make package
scripts/check-package.sh
```

The app, disk image and checksum appear under `dist/`. See [packaging options](README.md#build-from-source) for a single architecture, the optional Qwen3 helper, signing and notarization. The model weights are a separate download or verified file import.

### Contribute a module

Daymark uses the [MIT License](LICENSE). Read [the contributor checklist](AGENTS.md) and [platform contract](docs/Platform.md). Start with one question the widget should answer. Register the module in [Modules.swift](Sources/Daymark/Platform/Modules.swift), share the query between its page and widget, then test the route from the displayed count to the exact records. Include an empty state, keyboard access and checks for both appearances. Keep personal workspaces, credentials and build products out of commits.
