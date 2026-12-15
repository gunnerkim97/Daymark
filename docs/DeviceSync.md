# Sync devices

Keep selected Daymark records on your Mac, iPhone and iPad. Each device owns a local SQLite workspace and can work offline. Open Daymark on two paired devices on the same local network to exchange saved changes. A phone and tablet can sync while the Mac sleeps.

**Pair only devices you trust with every category you enable.** Anyone with the invitation can join the group and read, change or delete shared records. If you already have work on a Mac, [save a backup](Backups.md) before pairing. Deletions travel too.

## Pair your devices

Use Daymark for macOS 14 or later, iOS 17 or later, or iPadOS 17 or later. Allow local network access when prompted.

| Device | Where to start |
| --- | --- |
| Mac | Settings → This Mac → Sync devices… |
| iPhone or compact iPad | More → Sync devices |
| iPad with the sidebar visible | Sync devices at the bottom of the sidebar |

1. On the first device, review **Share both ways**. Tasks and projects start selected. Choose **Create a private group**.
2. Choose **Copy invitation** and confirm. Transfer the entire value privately to the next device. Keep it out of screenshots, logs, public issues and shared clipboard histories.
3. On that device, choose categories, paste the invitation and select **Join and start syncing**. Exchange can start immediately.
4. Compare the eight characters beside the status on both devices. Different values indicate different groups. Check **In common** and save a small test task. Open it on the other device, change its title and confirm the change returns.

Repeat steps 2–4 for each additional device using the same invitation. Each device belongs to one group at a time.

![The iPhone preview shows sync off, with tasks and projects selected for a future group](images/mobile/phone-sync.svg)

## Decide what travels

Each pair shares only categories both devices enable. **In common** lists categories shared with at least one connected device. A third device can forward an earlier change when it reconnects.

```mermaid
flowchart LR
  mac["Mac<br/>Tasks and notes"] <-->|Tasks| phone["iPhone<br/>Tasks"]
  phone <-->|Tasks| pad["iPad<br/>Tasks and notes"]
  mac <-->|Tasks and notes| pad
```

| Category | Included | What to watch for |
| --- | --- | --- |
| Tasks and schedule | Task text, dates, steps, repetitions, prerequisites and reminder offsets | Set and receive reminders on Mac. Mobile preserves offsets without scheduling notifications. |
| Projects and milestones | Project details, milestones and task references | A task reference can arrive before its task. |
| Library notes and links | Text, tags, sources, decisions, meetings and digests | A saved digest can already contain task titles or agent output. Structured notes are read-only on mobile. |
| Habits and check-ins | Habit definitions, goal history, manual amounts and skips | Task totals depend on available tasks. Focus history stays local. |
| Private diary entries | Saved entries and source references | Off by default. Unpublished diary drafts stay local. |

Selection covers **all** records in the category, including existing records, unresolved alternatives, future changes and deletions. Turning off one category leaves its previous copies in place. A reference does not grant access to another category. Text already copied into an enabled record travels with that record.

Treat **#private**, **#no-memory** and **#비공개** as search filters. On mobile they exclude tasks and notes from global search and Connections. They do not exclude records from a selected sync category. Keep the category off if it contains records you do not want to share.

A shared task may show **Unavailable project** if its project has not arrived or the Projects switch is off. You can edit the task while retaining its project reference. Choosing **None** deliberately removes that reference, and the change travels to other devices.

Agent histories, credentials, timers, local files, model indexes and widget positions stay on their device. Hiding a desktop module leaves sync permissions unchanged.

## Choose between edits

Suppose you edit a note on a train while a second device edits the same note at home. On reconnect, both show the same version. Daymark keeps the other text for review. It treats the whole record as one edit, even if each device changed a different field.

1. Open **Sync devices → Choose between edits**. Compare **Current** and **Other edit**. A deleted record appears as **Deleted**.
2. Preserve any details you need from both versions in a separate note. To postpone the choice, select **Cancel**.
3. Select **Keep this version** or **Keep deletion**, then **Use this version**. The choice travels to other paired devices. Review additional alternatives separately. If the record changed during review, open the comparison again.

Two offline completions of the same [repeating task](Recurrence.md) create one successor ID. Different timestamps or schedules can still require review of the completed task and its successor separately.

Changes to different tasks can make each wait for the other. If **Tasks** shows a prerequisite loop, open one of the listed tasks and remove the incorrect prerequisite. Save and check the list again.

**Backups capture the current version.** Save any alternate text you need before moving devices. Manual backups and pre-import snapshots omit hidden conflict bodies, deletion markers, sync triggers and peer history. The original workspace retains its unresolved edits.

## Pause, leave or reconnect

| Situation | Action |
| --- | --- |
| Change categories | Adjust the switches and select **Apply sharing changes**. To stop everything, choose **Pause sync**. |
| Work offline | Keep editing. On iPhone and iPad, return to Daymark to reconnect. After a manual pause, select **Resume sync**. |
| Waiting for devices | Keep both apps open, check local network access and confirm the network allows devices to discover each other. Use **Reconnect** if shown. |
| No shared categories | Enable the same category on both devices and apply the changes. |
| A workspace was replaced | Review the local records and group before resuming. Replacement detection can pause sync to avoid carrying over stale delivery progress. |
| Lost device or exposed invitation | Choose **Leave group…** on every trusted device. Create a fresh group and pair only those devices. Leaving removes the saved invitation locally. Existing copies remain elsewhere. |

An invitation stays valid for its group after the clipboard copy expires. There is no per-device revocation or remote erase. Review existing records and unresolved versions before enabling a category in a new group.

## How delivery works

- **Discovery and transport.** [DaymarkSync](../Sources/DaymarkSync/Transport) uses Bonjour on `_daymark-sync._tcp` with a fresh service alias, then a direct TCP connection. The versioned invitation contains a random 32-byte group secret and a transcription checksum. The app saves the invitation in this device’s Keychain. Each connection uses HMAC-SHA256 proofs, ephemeral X25519 keys, directional HKDF-derived keys and ChaChaPoly authenticated frames. The short group label helps compare invitations. Group members share the same trust level.
- **Timing.** The [session](../Sources/DaymarkSync/SyncSession.swift) checks for saved changes about every half second and retries unacknowledged data after five seconds. Discovery, the initial copy, queueing and screen refresh add time. There is no cloud relay or guaranteed delivery deadline. **Updates sent** counts acknowledged records across peers. **Changes received** counts merged changes, including conflicts. Both counters restart with a session.
- **Storage.** [SQLite triggers](../Sources/DaymarkSync/Replica/ReplicaDatabase.swift) collect changed IDs from workspace writers, including the CLI. The app handles the network exchange. Each peer and category has a delivery cursor. The [merge store](../Sources/DaymarkSync/Replica/ReplicaStore.swift) validates and commits each complete batch atomically. An interruption can leave related categories temporarily out of step.
- **Conflicts and limits.** [Version vectors](../Sources/DaymarkSync/Replica/ReplicaVersion.swift) distinguish edits that build on an earlier version from edits made independently. A deterministic ordering selects the displayed version without relying on device clocks. The current limits are 16 connected peers, 64 records per batch, 512 KiB chunks and a 16 MiB encoded batch including alternatives. A record can retain up to 32 concurrent versions with up to 128 counters per version. An invalid or oversized update can hold up later changes. Keep local copies and review the affected category before retrying.

## Verify a build

Run `scripts/check-device-sync.sh` with full Xcode installed. The script checks the shared models against the iOS 17 deployment target and runs [replica and transport tests](../Tests/DaymarkSyncTests) plus [record round trips](../Tests/DeviceSyncRoundTripTests) with temporary databases, synthetic discovery and loopback TCP. Preview workspaces and custom `DAYMARK_DATABASE` paths do not join a saved group.

The [simulator trial](../Mobile/Tests.md#run-the-three-device-trial) passed with a Mac helper process, an installed iPhone app and an installed iPad app. They exchanged a task, completion and note. With the Mac disconnected the tablet edited the note and the phone updated a habit. The Mac received both on reconnect, and the final task edit reached every peer. The test supplies temporary discovery information on localhost.

For a physical-device check, use disposable workspaces. Pair three devices as in the diagram. Confirm a note reaches only the two devices sharing notes. Put the Mac to sleep and verify that a task edited on the phone reaches the tablet. Pause the tablet, edit the same task differently on both devices, then resume. Resolve the conflict once and verify the result on all three devices after reopening Daymark. Check actual network discovery and permission prompts separately from the loopback tests.
