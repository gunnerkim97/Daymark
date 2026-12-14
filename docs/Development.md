# Daymark development handoff

This log is part of the source checkout. Use the latest entry, the [module contract](Platform.md), [working instructions](../AGENTS.md) and the current Git diff together. Commands below run in the project root on a Mac. All dates in this log use Seoul time.

## Where to start

- Daymark is a Swift package for macOS 14 and later. The native app, command-line client and stdio MCP server share DaymarkCore. The first launch creates an empty workspace. Examples are optional fixtures.
- Start with `git status -sb` and `git log --oneline -15`. Check for in-progress work before changing shared files. Local builds and private assessment notes use the ignored `.build`, `.audit` and `dist` directories. Source, tests, architecture notes and reproducible checks belong in Git.
- Follow [verification](Platform.md#verify-the-complete-route). The test scripts use isolated temporary workspaces. For CLI experiments explicitly set `DAYMARK_DATABASE` to a fresh temporary path. Keep personal workspaces, calendars, accounts and credentials out of development checks.
- All development and distribution artifacts stay local. The default package uses ad hoc signing. No signing identity, license or public distribution destination has been selected.
- The [module index](../README.md) links to individual guides. Research and acceptance reports live in [research](research/) and [audits](audits/). Every significant change needs an entry below with its result, reproduction steps or related tests, and remaining limits.

## December 14, 2026

### Initial delivery through 22:54

- Built the shared Swift package, local record store, accessible Mac navigation, dashboard grid, CLI and MCP clients. Commit `19cded6` is the initial integration point. Follow the subsequent history for the native workspace and provider changes.
- Added planning, research, decisions, explicit graph links, local search, agent execution, status and usage tracking. Existing [Map](WorkspaceMap.md), [Recall](Recall.md) and [Note paths](MemoryPaths.md) work without a model. They are useful independent baselines for memory quality comparisons.
- Later modules include habits, goals, canvas, people, agent proposals, screenshot proofs, Table Lab, Rehearsal, desks, timed shows, shared questions, private drafts and captioned recordings. Commit `a60ad3a` includes all of those. The associated core, CLI and hidden native interaction checks passed locally.
- The initial scheduler ran for 335 real minutes with competing workers. Across 335 checks it recorded 66 digests and one note per run. No duplicate run was observed. SQLite reported a healthy database. Reproduce with `python3 scripts/workday.py .build/debug/daymarkctl --minutes 335` after building. This result describes the earlier development binary.
- Local tests used Apple silicon, Command Line Tools and the repository’s assertion runner. Network integrations use fixtures or local test servers. Live provider sign-ins, Apple permissions, notarization and Intel hardware require separate verification.

### 22:54 work in progress

1. Integrate editing by example, smaller starter boards and the latest independent keyboard and visual review. Retest loading an old two-card layout, searching after zero results and repeated jumps to different proof issues and table selections.
2. Finish the private Diary editor with activity and history suggestions, Writing room and the isolated reading pack reader. Verify that sensitive prompt text and raw journal prose stay outside ordinary agent access.
3. Replace memory retrieval with a Rust-backed hybrid index while preserving the existing features. Keep canonical saved records and reviewed changes transactional in SQLite. Derived graph and vector indexes need independent deletion, recovery, measurements and read-only inspection. A local Rust toolchain was prepared for both Mac architectures. The engine and native bindings are in progress.
4. Verify the integration with measured English and Korean cases, source changes, conflicting statements, project scopes and blocked records. Package both executables and all required libraries. Check the mounted disk image and checksum. A successful test of an earlier release does not establish that the latest package works.

### 23:02 aligned controls and navigation

Editing by example passed the full isolated suite in `b210ade`. The new default layout, saved-board migration and module search fixes passed the native suite. See [visual review 7](audits/visual-7.md). Follow-up checks for repeated visits, locating a module by keyboard, table selection and PDF preview passed in the focused harness. The updated table sharing sheet uses a measured Grid. Use [the column guide](Platform.md#keep-the-columns-stable) on other pages. Diary, Writing room, widget sizes and the memory engine remain independent workstreams.

### 23:20 writing, reading and reflection

Writing room (`d110603`), Reading packs (`4698246`) and Diary (`11c200c`) are integrated. The shared snapshot passed 560 local test methods, the CLI suite and all hidden native interactions. See [Diary](Diary.md), [Reading packs](ReadingPacks.md) and their linked reviews. The earlier disk image built from `8d8002f` passed checksum, signature, mounting and packaged CLI checks with both Apple silicon and Intel slices. Intel execution remains unverified.

The in-progress memory build has a working Rust bridge, typed record adapters, policy checks, a source revision ledger and persistent vectors. One synthetic integration check merged two independent sources, rejected an unapproved diary entry, reused vectors and removed old search results on source changes. Continue with ranked briefings, review, tool access, visualization, the desktop module, packaging and independent evaluation. Keep semantic relevance and approximate vector index recall separate. No user records are needed to reproduce these checks.

### 23:59 local checkpoint and memory integration

The independently packaged checkpoint at `0f4513c` includes Diary, Writing room and Reading packs. The disk image passed checksum, mounting, packaged CLI and local signature checks. The original local-only distribution requirement remains in effect. Never assume that the example records belong to the person using the app.

The [Rust index](MemoryEngine.md) and [embedding providers](Embeddings.md) are now integrated. The initial memory service at `3c59a23` passed 581 portable test methods, 44 CLI scripts and the native interaction suite. The earlier Swift-only Map and source navigator remain useful independent views. Memory starts off. Enabling a source determines which record revisions may appear in the separate evidence catalog and Rust index. The SQLite workspace remains authoritative for records, human corrections and permissions.

[Dashboard sizes](WidgetSizes.md) landed at `5d85b6d`. All 29 modules at that point support Glance, Standard and Wide. Twelve support two views, split placements, Tall and Large. The isolated widgets build passed 563 core methods, 43 CLI scripts and 963 offscreen interaction assertions. Mixed-size grid tests exercised 390,620 combinations. The final sidebar wordmark adjustment also passed narrow-window screenshots. The portable source ZIP and complete Git bundle at this checkpoint were verified separately from the installer.

The next work is the native Memory page, source and permission management, scoped model handoffs, relationship extraction and the Atlas. Combine the independent changes before repeating the suite. Test both revocation and stale evidence immediately before use. In the synthetic 100,000-record workspace, the revised evidence catalog reported 212,000 current edges, a 176 ms statistics query and a 1.823 s one-source update. Full initial index construction took 317.466 s under concurrent builds, with embeddings disabled. Treat these as observations from a shared development machine.

## December 15

### 00:50 Seoul time

The native [Memory](Memory.md) page, [Atlas](MemoryAtlas.md), paired widgets and directional path viewer are integrated. Rust traversal excludes status values and dates as bridges between unrelated sources. The Graph and Library views remain available with Memory turned off.

The [agent session study](research/session-memory.md) runs 99 previous sessions before briefing a new agent. At `40d4739` the shared build passed 620 test methods, CLI checks, native interaction checks and the session study. On this fixture, English and Korean handover requests each returned seven relevant outcomes with seven citations in an estimated 736 tokens. The compact test retained four of seven at the smaller budget. Searching for the literal identifier returned one outcome in an estimated 157 tokens. These are synthetic examples with estimated context costs. They do not measure billed model usage.

The [provider extension guide](MemoryProviders.md) and opt-in Goal plans landed at `8b5b8ec`. The isolated build passed 625 test methods and 53 focused interaction checks. The next integration combines privacy fixes, passage-level extraction review and direct management of saved copies. See the [privacy review](audits/memory-privacy.md). Test deletion from a second connection and with Memory off. Rebuild disposable indexes after a permission or format change. The source workspace remains the authority.

### 00:54 permission checks and saved copies

The combined build through `55cb6ab` passed 665 core test methods, Rust and command-line tests, the [suggested relationship review](MemoryExtraction.md) with a private fixture endpoint and the hidden native interaction suite. Read [privacy findings](audits/memory-privacy.md) before adding a new source. The new rules invalidate prior derived indexes, cached vectors and receipts. Older corrections may lack origin metadata.

Saved copies (`2becf54`) keeps a separate way to delete one entry, correction, proposal or imported file while indexing is off. It lists types, dates, IDs and size without titles or excerpts. Only the desktop can access it. Four isolated core methods and 56 native Memory checks passed including a changed copy, an excluded parent and disabled Memory. The first test compared an in-memory creation date to one stored at second precision. It now checks the original workspace bytes before and after cleanup.

### 01:22 search and the offline model

- The [100,000-source measurements](MemoryEvaluation.md) cover batched indexing in `38fc2f5` and the change stamps in `6ea07f3`. Stamp reuse requires a pinned read on the same connection. Retain the second-writer and permission-revocation tests when changing the fast path.
- [Question-level checks](MemoryValidation.md) cover search filtering at `555431f` and prefix collisions at `7cd30a3`. The latter improves the small catalog but still misses the parents of 640 similar codes. The next Rust change keeps standalone labels whole.
- [Layout review 8](audits/visual-8.md) documents the alignment checks in `9b6ae85`, including the Settings shortcut and grouped score rows.
- [Local Qwen](research/local-qwen.md) in `566aff5` passed the combined 686 core tests, 26 Rust tests, CLI and native interaction checks. Use `DAYMARK_QWEN=1 scripts/package.sh` for a release with its Apple silicon helper. The separate model import and removal were exercised using a synthetic home. The in-app network download still needs a manual check.
- The recovery image at `81306e0` passed the SHA-256 and mounted signature checks. The CLI, Swift app and Rust library each have arm64 and x86_64 slices. This image predates the changes above.

### 01:35 tracking changes

[Watchlist](Watchlist.md) at `dd5df9c` followed by `f899ef2` compares saved versions, preserves UTF-8 byte order marks and links a task to a precise source line. The final comparison layout was checked at 610 × 555. The full shared build through `8a9c52a` passed 708 Swift test methods, 28 Rust tests, CLI and native checks. See the [whole-identifier study](MemoryValidation.md) for the 2,500-sibling result and [the local Qwen study](research/local-qwen.md) for bilingual results with fewer excerpts.

The next integration adds [briefing changes](Memory.md#check-an-earlier-briefing), the corresponding CLI and MCP tool, and transactional per-project source totals. A forgotten single-claim entry previously left a 12-token estimate in a test workspace. Check that the entry disappears from the sources list and baseline while the original remains accessible in saved copies. A separate literal passage can still have the same words. Use the explicit source exclusion to withdraw the whole source. A previous catalog with forget decisions rebuilds once on upgrade.

### 02:00 reviewed tasks, file ownership and routes

- The [briefing change check](Memory.md#check-an-earlier-briefing) shipped locally in `900e83a`. Project totals and forgetting at `d246749` passed the 250,000-record [workspace study](MemoryEvaluation.md#per-project-totals-and-larger-workspaces). Search remains quick after warmup. Updating one record still took 5.443 seconds in that run.
- [Workshop](Workshop.md) at `8e8e520` converts meeting notes and checklists into editable task batches. [File claims](FileClaims.md) at `020cba5` coordinates workers sharing a repository. Claims are voluntary and never lock actual files. The [first task card](Capture.md#on-an-empty-today-card) at `7616466` keeps a plain title quick to save and offers review for English and Korean shortcuts.
- The shared build through `7c884ec` passed 745 Swift methods, 28 Rust tests, CLI, both MCP revisions and the full hidden native interaction suite. The separate three-client ownership race completed 24 rounds. No external account was used.
- [Dispatch](Dispatch.md) at `8647bf0` handles up to six stops on one day with manual travel estimates, alternative orders, reviewed booking and guarded release. Time away counts as ordinary planned work. The combined build passed 768 Swift methods, Rust, CLI and 58 focused native checks. Seventeen modules now have paired widget views.
- The next Memory integration adds [questions with cited answers](MemoryAnswers.md), [reviewed source origins](MemoryOrigins.md) and [older Atlas searches](MemoryAtlas.md#find-an-older-match). To repeat their separate native checks, use the scripts in each guide. The question and extraction checks use synthetic replies from an isolated loopback server. Never use a real workspace for the fixtures.

### 02:29 answering questions, reviewing evidence and recording changes

- [Ask Memory](MemoryAnswers.md) at `03ca34b` checks an answer against a single approved message and exact quotations. [Source origins](MemoryOrigins.md) at `f8c7671` distinguishes multiple copies and reviewed firsthand accounts. The joint build passed 777 Swift methods, 28 Rust tests, CLI, both MCP revisions and all hidden interactions. Loopback tests removed invented quotations and blocked expired consent. A matching quote alone cannot establish correctness.
- [Atlas search](MemoryAtlas.md#find-an-older-match) at `8b3c14d` searches beyond the first 160 claims. [Compaction](MemoryCompaction.md) at `8af0651` reduced the median time for the next eight edits on the same 50,000-source workspace from roughly 1 s to 105.5 ms. An older snapshot still needs a full first pass. The combined version passed 778 Swift methods, 34 Rust tests, CLI and the focused Atlas pass.
- [Folder updates](MemoryCollections.md) at `f11c170` keeps imported records stable across reviewed edits. Its tests included a delayed commit behind an independent writer. [Decision updates](DecisionUpdates.md) at `e0f9810` follows the versions shared with each person. Both changes built together with 809 Swift methods, Rust, CLI and both MCP versions. Separate native runs covered four folder layouts and both appearances for the conversation log. The tests use a substituted file chooser and disable clipboard writes.
- [Paper return](PaperReturn.md) is next. The isolated native suite passed 1,158 assertions. The optical study used synthetic scans. The two-client test repeated confirmation and undo 32 times. Reproduce them with `scripts/paper/study.sh` and `scripts/paper/race.sh`. Review the resolution limits before treating a photo as usable.
- The mounted recovery image at `e70e708` passed checksum, deep local signature and isolated CLI checks. The main executable, CLI and Rust library contain both Mac architectures. The bundled Qwen helper runs on Apple silicon. The checkpoint predates all changes in this entry. Build a fresh package from the intended commit before transferring it.

### 02:52 paper checklists, the semantic map and returning sessions

- [Paper return](PaperReturn.md) at `f7d2164` passed integration with 831 Swift tests, 34 Rust tests, CLI, both MCP revisions, the hidden native suite and the narrow folder review. The image study found all 636 boxes across 64 synthetic pages. In the separate stress set the scanner rejected eight low-resolution images, and one blurred blank was uncertain. Manual approval is always required. These results do not cover physical printers or scanners.
- [Backup reports](Backups.md#check-for-changes-from-an-agent) at `8d5ae7f` restrict agent-facing counts, historical changes and totals. The app keeps a complete local inventory. Synthetic current and historical private categories stayed out of the CLI and both MCP revisions. A recovery source ZIP, complete Git bundle and concept archive for this commit passed local checksums.
- [Topics](MemoryTopics.md) maps a page of approved evidence using one existing embedding per claim. It uses the original cosines for the ranked list. The release study independently checked 12,720 scores on 160 passages, with 21 identical projections and a 103 ms median warm read. Run `scripts/memory/study.sh topics` and `scripts/check-memory-topics.sh`. The integrated core, CLI and MCP checks passed. The combined native build is still being verified.
- [Returning clients](MemoryHandoffs.md) can opt into a compact update when they already have the exact prior context. Three synthetic runs each covered 100 sessions. On each transport, 97 updates reconstructed a fresh response exactly and two changes to permissions invalidated the old receipt. Ordinary agent messages retain a complete preview. The estimate compares evidence text only. Try `scripts/check-memory-reuse.sh` to see the new desktop comparison. The joint build is in progress.
- Local scratch work continues on saved Memory questions, Before I start, Days together, a ninth independent layout review and two different million-item studies. Preserve the independent fixtures while these studies are running. No new million-scale measurement is claimed in this entry.

### 03:20 project checks, private questions and comparing paths

- The joint [returning sessions](MemoryHandoffs.md) and [Topics](MemoryTopics.md) build at `1b704b8` passed 840 Swift methods, 39 Rust tests, CLI, both MCP versions and hidden desktop checks. The source and repository recovery copies at `95bb83c` include both. The disk image is building separately.
- [Before I start](Before.md) at `281c3de` brings confirmed lessons and personal checks to the start of Focus and agent requests. That build passed 862 Swift methods, 39 Rust tests, CLI, both MCP versions, the hidden interaction suite and dedicated checks in two appearances.
- [Follow a question](MemoryFollowing.md) and [Days together](DaysTogether.md) passed a joint 885 Swift methods, 39 Rust tests and tool checks. The desktop pass is running. Saved questions are explicit records. The comparison keeps fingerprints of the earlier answer instead of its text.
- [Visual review 9](audits/visual-9.md) covered the sidebar, singular and plural units in Table Lab, and how to choose a dashboard layout. [Compare paths](MemoryRoutes.md) can look for a second explanation with no shared source records. The combined build passed 891 Swift methods, 40 Rust tests and tool checks. Native integration is underway.
- The new session review, project priorities and tag privacy work are still isolated. Both million-item measurements are still accumulating real results. Do not use the number of generated inputs as a retrieval result.

### 04:12 source changes and agent briefings

- The desktop passes for Days together, Follow a question and Compare paths completed. [Check the brief](BriefReview.md) is in `36d762e`. Its 65 dedicated checks ran in both appearances.
- The build through [Session review](MemoryImpact.md) and the private-tag changes passed 930 Swift methods, 40 Rust tests and the CLI and MCP suites. The next build including [priorities](MemoryPriorities.md), [indexing](MemoryIndexing.md), [Compare dates](MemoryIntervals.md) and [Blind trials](Trials.md) passed 962 Swift methods, 40 Rust tests and the tool suites. Joint desktop checks continue. The indexing, date chart and priorities each passed their separate native checks in both appearances.
- A native test revealed an intermittent loss of [numbered citations](MemoryCitations.md). Deleting the newest record of a kind lowered that kind’s highest sequence, triggering a restore check. The fix compares the remaining count and SQLite’s retained allocation counter. A smaller set with a valid counter can remove the deleted rows incrementally. A rewound counter, different workspace file or changed source permissions still prevents replay. The new second-connection deletion test failed on the original code. All six citation tests then passed in Seoul and New York, including a simulated rewind. `scripts/check-memory-reuse.sh` passed twice, once in each appearance. It verifies that the second citation keeps its position when the first is removed.
- [Memory evaluation](MemoryEvaluation.md) records the first full study with a million synthetic source records. The separate study with a million real sentence vectors is still encoding. Search by example, the worker outcome review, a Memory practice exercise, Return windows, Bilingual figures and Plan B are in separate builds.

### 05:08 delivery, Memory and comparison work

- [Waiting on whom?](Waiting.md) joined [Plan B](PlanB.md), [Return windows](ReturnWindows.md) and [Bilingual figures](BilingualFigures.md). There are now 44 optional modules. The [first project](FirstProject.md) rehearses a Korean and English print correction. The native guide now has hands-on examples for Diary, Writing room, Memory, Blind trials and Bilingual figures.
- [Visual review 10](audits/visual-10.md) found two remaining alignment problems. Choosing a destination now brings complete rows into view. Project fractions have separate completed and total columns. Both themes passed the navigation and widget checks.
- [Project approval](Memory.md) now binds private run access to the original project. Inspect the projected fields before enabling access. Tests exercise moving a task between projects, missing projects and revocation in the desktop engine and both MCP versions. [Handoff and day review](AgentSkills.md) provide portable workflows. Review them before giving a client access.
- The release candidate at `587caaa` passed 1,072 Swift methods, 41 Rust tests and the CLI and MCP suites. The focused desktop run passed 393 checks. A broader desktop run stopped at Watchlist’s first keyboard shortcut. With a controlled 1.05-second delay, the test sent a key before a saved version had loaded. A debug-only change waits for the line in the accessibility tree. Each shortcut is still sent exactly once. The isolated checks passed both with and without the delay.
- A separate first-project check found that [Diary](Diary.md) could omit a just-finished task until the next minute. The test used a second connection to record a Focus session. Both events were missing before the clock advanced. The new code reads the current time on timeline cache misses, while keeping a fixed preview clock. The corrected build showed the task immediately and both events after the Focus update in Seoul and New York.
- [Memory acceptance](MemoryAcceptance.md) now includes an independent [missing-answer study](MemoryAbstention.md). Both tools found 40 of 42 required passages. A question with no answer can retrieve the exact same passage as an answerable question. Agents need to check what each quotation establishes.
- A separate universal build includes Diary refresh, the Watchlist check and comparison of two exported Memory files. The comparison reads only the chosen copies. Additional package verification, a repeat run of the million-vector study and the post-compaction workspace experiment are in progress.
