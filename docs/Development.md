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
