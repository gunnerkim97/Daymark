# Workspace privacy review

15 December 2026, Seoul. The starting build was `7116aa5637fda75d311e689c579e8acea779c7a1`. The checks used disposable workspaces, the native Rust index, local CLI and MCP processes and hidden preview windows. All names, permissions, tasks, calendar blocks and responses were synthetic.

## A private tag reached Memory

The Library and Tasks editors accept a leading number sign. A CSV or workspace import can retain the original array of labels. A full-width `＃` can also survive an edit. The shared privacy check used to recognize the Korean label `비공개` only without a prefix.

I created six records in the original CLI with Memory enabled for Tasks, Library and Goals. A search returned a tagged note, an imported note, a tagged task, its linked note and a goal with a tagged target. It also returned the public control with a longer label, `비공개자료`. I saved one retrieval receipt for each.

Opening that exact workspace with the updated CLI left **one public source**. The first read rechecked five records, including the dependent note. The five earlier receipts each returned an unavailable position and no private text. The public receipt still returned its original context. An older catalog with only the public record upgraded without reprocessing a source.

[The shared check](../../Sources/DaymarkCore/Memory/MemoryPassages.swift) folds case, character width and canonical spelling before comparing whole tags. It recognizes `private`, `no-memory` and `비공개` with or without a leading hash. The [catalog upgrade](../../Sources/DaymarkCore/Memory/MemoryTagScreen.swift) runs after access checks. It passes newly restricted records to the existing update path, including dependencies, names, relationships and vector references. It does not edit the source records or their grants.

[The regression tests](../../Tests/DaymarkCoreTests/MemoryTagTests.swift) cover the editor, CSV arrays, ordinary and full-width hashes, decomposed Hangul, similar public words and older checkpoints. A separate legacy fixture seeded two synthetic vectors in SQLite and the Rust index. The public vector survived. The private vector disappeared from both stores. An approved agent reply linked through a newly private task also disappeared while its original grant stayed intact. The tests additionally exercise Days together, Before I start, Following, Watchlist and Paper return. The [MCP test](../../Tests/CLI/memory.py) keeps each client connected while a separate process changes a task tag. Search and receipt inspection lose the linked note immediately. A client separately permitted to read that note through Library still can.

## Notification access

The desktop previously scheduled reminders from all tasks while alerts were on. A timer started through the CLI could also schedule a notification with Focus disabled. A delivered reminder could reopen a task after its module had been turned off.

The desktop now checks each module when preparing pending notifications and again before following an old alert. Disabling Tasks removes task reminders. If Focus is still on, a linked timer gets a generic completion message. Changing a dashboard widget alone leaves notifications intact. Reloading settings also reconciles pending requests.

[The hidden fixture](../../Sources/Daymark/Platform/MiniFocusChecks.swift) exercises plans and destinations with an externally started timer, module changes, a simulated old click and a preference restore. It never requests system permission or posts a real notification. An alert already delivered can remain visible in macOS Notification Center.

## Other boundaries checked

| Surface | Expected boundary |
| --- | --- |
| [Days together](../DaysTogether.md) | A private task stays fixed behind a generic title. Only plans selected for sharing contribute to the three tool totals. Participant schedules remain in full backups and outside portable exports. |
| [Before I start](../Before.md) | Personal checks on private tasks remain available to the person on the Mac. Their task counts stay out of the shared totals. Memory checks require a current approved passage and cannot be shared. |
| [Following](../MemoryFollowing.md) | A comparison can report a departure without retaining the old passage. Saved questions remain private workspace text. No ordinary client command lists those questions. |
| [Agents](../AgentMemory.md) and [Diary](../Diary.md) | Selected runs and entries need their own revision grants. A direct request, a separately saved outcome and a full workspace backup can have different retention rules. |
| [Writing](../Writing.md), [Listening](../Listening.md) and [Table Lab](../TableLab.md) | A shared section, caption excerpt or finding has its own scope. Revoking that share blocks the matching tool. Independently saved notes keep their Library permissions. |
| [Backups](../Backups.md) | The CLI status report shows only approved categories. A full backup can contain private records and prior permissions. |

## Verification and limits

The focused tag suite passed with `TZ=Asia/Seoul` and `TZ=America/New_York`. The CLI fixtures passed for Memory, agent briefings, Before I start, Days together, Watchlist, Paper return, backup status, Private drafts, Listening, Table Lab, Writing room and Transforms. These include live MCP checks on both the 2025-11-25 and 2026-07-28 protocols. The agent test used a synthetic loopback responder.

Private tags restrict the features that honor them. They do not encrypt the database or revoke ordinary task and note tools, directly reviewed attachments, copies a client already received or earlier exports. These checks did not use personal data, live calendars, Keychain credentials, model accounts or external services. They do not establish physical erasure or OS-level notification delivery.
