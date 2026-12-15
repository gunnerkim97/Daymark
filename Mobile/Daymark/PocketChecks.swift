#if DEBUG
import Foundation

/// A simulator preview owns a fresh Sample.sqlite in a UUID-named temporary
/// folder. The checks never attach an account, pair a device or start transport.
@MainActor
enum PocketChecks {
    private static var started = false

    static func run(_ store: PocketStore) {
        let environment = ProcessInfo.processInfo.environment
        guard !started, environment["DAYMARK_MOBILE_PREVIEW"] == "1",
              environment["DAYMARK_MOBILE_CHECKS"] == "1" else { return }
        started = true
        let token = UUID(uuidString: environment["DAYMARK_MOBILE_CHECK_ID"] ?? "")?.uuidString ?? "manual"
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        let report = temporary.appendingPathComponent("DaymarkChecks-\(token).txt")
        let url = store.database.url.resolvingSymlinksInPath()
        let root = url.deletingLastPathComponent()
        var lines = [String]()
        do {
            guard url.lastPathComponent == "Sample.sqlite", UUID(uuidString: root.lastPathComponent) != nil,
                  root.deletingLastPathComponent().path == temporary.path else {
                throw DaymarkError("Expected the disposable mobile preview store.")
            }
            try exercise(store, root: root) { lines.append("Passed " + $0) }
            lines.append("PASS " + token)
        } catch {
            lines.append("FAIL \(token) " + error.localizedDescription)
        }
        let output = lines.joined(separator: "\n") + "\n"
        print(output)
        do { try output.write(to: report, atomically: true, encoding: .utf8) }
        catch { print("Could not save the mobile check report.") }
    }

    private static func require(_ condition: Bool, _ explanation: String) throws {
        if !condition { throw DaymarkError("Check failed for " + explanation) }
    }

    private static func rejected(_ operation: () throws -> Void, _ label: String) throws {
        do { try operation() }
        catch is DaymarkError { return }
        throw DaymarkError("Unexpectedly accepted " + label)
    }

    private static func exercise(_ store: PocketStore, root: URL, passed: (String) -> Void) throws {
        try PocketAlertChecks.run(passed: passed)
        try PocketQuickAddChecks.run(root: root)
        passed("English and Korean quick add, ambiguity and stale project protection")
        try PocketFindTimeChecks.run(root: root, passed: passed)
        try PocketShortlistChecks.run(root: root, passed: passed)
        try PocketMeaningChecks.run(passed: passed)
        let db = store.database
        let planner = Planner()
        let day = planner.addingDays(3, to: store.now)
        let project = Project(name: "Orchard edition")
        try store.saveProject(project, replacing: nil)
        var task = WorkItem(title: "Lay out the foldout")
        task.projectID = project.id
        task.steps = [Step(title: "Check the gutter")]
        task.tags = ["layout"]
        task.day = day
        task.minute = 1_425
        task.duration = 45
        task.deadline = planner.addingDays(1, to: day)
        task.repetition = .daily
        try store.saveTask(task, replacing: nil)
        let reference = Note(title: "Reference sheets")
        try store.saveNote(reference, replacing: nil)
        var survey = Note(title: "배나무 관찰 일지", body: "Canopy samples and [[Reference sheets]].")
        survey.taskID = task.id
        try store.saveNote(survey, replacing: nil)
        let second = try PocketStore(database: Database(url: db.url))
        guard let original = second.tasks.first(where: { $0.id == task.id }),
              let savedNote = second.notes.first(where: { $0.id == survey.id }) else {
            throw DaymarkError("Expected the new records after reopening.")
        }
        let tomorrow = planner.day(planner.addingDays(1, to: day), tasks: second.tasks)
        try require(original.day == day && original.steps == task.steps && original.projectID == project.id &&
                    original.deadline == task.deadline && second.projects.contains(where: { $0.id == project.id }) &&
                    tomorrow.blocks.contains(where: { $0.id == task.id && $0.continuesFromYesterday && $0.end == 30 }),
                    "record identity, dates, steps and overnight schedule")
        passed("project, task, note and overnight schedule after reopen")

        var changed = original
        changed.priority = 3
        try second.saveTask(changed, replacing: original)
        try rejected({ try store.saveTask(original, replacing: original) }, "a stale task revision")
        var revisedNote = savedNote
        revisedNote.tags = ["과수원"]
        try second.saveNote(revisedNote, replacing: savedNote)
        try rejected({ try store.saveNote(savedNote, replacing: savedNote) }, "a stale note revision")
        store.tick()
        try require(store.tasks.contains { $0.id == task.id && $0.priority == 3 }, "external refresh")
        try rejected({ try store.deleteTask(changed) }, "deleting a task linked to a note")
        passed("cross-connection revision checks and linked-task deletion guard")

        let count = store.tasks.count
        store.toggle(changed)
        guard let completed = store.tasks.first(where: { $0.id == task.id }), completed.isDone, let next = completed.nextID,
              let repeated = store.tasks.first(where: { $0.id == next }) else {
            throw DaymarkError("Expected a completed task and one repeat.")
        }
        try require(repeated.day == tomorrow.date && repeated.minute == 1_425 && !repeated.isDone, "next civil date")
        store.toggle(completed)
        guard let reopened = store.tasks.first(where: { $0.id == task.id }), !reopened.isDone else {
            throw DaymarkError("Expected the task to reopen.")
        }
        store.toggle(reopened)
        try require(store.message == nil && store.tasks.count == count + 1 &&
                    store.tasks.contains { $0.id == task.id && $0.isDone && $0.nextID == next }, "repeat identity")
        passed("complete, reopen and complete without duplicating the next occurrence")

        var entry = DiaryEntry(day: day)
        entry.text = "PrivateCanary"
        let draft = try DiaryDraft(entry).checkpoint(in: db)
        let restored = try Database(url: db.url)
        guard let recovered = try restored.get(DiaryDraft.self, id: draft.id), recovered == draft else {
            throw DaymarkError("Expected local draft recovery.")
        }
        let committed = try recovered.commit(in: restored)
        try rejected({ _ = try draft.checkpoint(in: db) }, "overwriting a committed draft")
        let pending = try DiaryDraft(committed).checkpoint(in: db)
        store.tick()
        try require(store.journal.contains(committed) && pending.id != draft.id, "diary draft replacement")
        passed("private diary draft recovery, commit and stale checkpoint rejection")

        let graph = try PocketConnections(.init(store))
        let tasks = try graph.search("배나무".decomposedStringWithCanonicalMapping, kind: .task)
        let notes = try graph.search("#과수", kind: .note)
        let hidden = try graph.search("PrivateCanary", kind: nil)
        try require(tasks.direct.isEmpty && tasks.linked.map(\.id) == [WorkReference(.task, task.id)] &&
                    notes.direct.map(\.id) == [WorkReference(.note, survey.id)] &&
                    notes.linked.map(\.id) == [WorkReference(.note, reference.id)] &&
                    hidden.direct.isEmpty && hidden.linked.isEmpty, "scoped graph results")
        passed("Korean and tag search, linked task, written reference and diary exclusion")

        let first = WorkItem(title: "Prepare proofs")
        var last = WorkItem(title: "Print copies")
        last.waitsFor = [first.id]
        try store.saveTask(first, replacing: nil)
        try store.saveTask(last, replacing: nil)
        guard let initial = store.tasks.first(where: { $0.id == first.id }) else { throw DaymarkError("Missing prerequisite.") }
        let dependencies = TaskDependencies(store.tasks)
        try require(dependencies.downstream(of: first.id).contains(last.id) && dependencies.blocked(last),
                    "prerequisite picker eligibility")
        var cycle = initial
        cycle.waitsFor = [last.id]
        try rejected({ try store.saveTask(cycle, replacing: initial) }, "a prerequisite loop")
        try rejected({ try store.deleteTask(initial) }, "a referenced prerequisite deletion")
        passed("prerequisite links, cycle detection and deletion guards")

        let session = FocusSession(task: completed, minutes: 1, now: Date().addingTimeInterval(-100))
        try db.save(session)
        store.tick()
        guard let habit = store.habits.first(where: { $0.measure == .manual }) else { throw DaymarkError("Missing sample habit.") }
        store.record(habit, count: 1)
        guard let checked = store.habits.first(where: { $0.id == habit.id }) else { throw DaymarkError("Missing updated habit.") }
        try require(store.message == nil && store.amount(checked, on: store.now) == 1 &&
                    store.sessions.contains { $0.id == session.id && !$0.active && $0.accumulated == 60 },
                    "habit check-in and timer recovery")
        passed("habit check-in and expired focus timer recovery")

        let backup = root.appendingPathComponent("Recovered.sqlite")
        try db.backup(to: backup)
        let copy = try PocketStore(database: Database(url: backup))
        let retained = try copy.database.get(DiaryDraft.self, id: pending.id)
        try require(copy.tasks.contains { $0.id == task.id && $0.nextID == next } && retained == pending &&
                    copy.notes.contains { $0.id == survey.id && $0.taskID == task.id }, "independent backup")
        passed("independent SQLite backup with task links and local draft")

        try replicate(store, root: root, task: task.id, passed: passed)
    }

    /// Exercise the production wire format and revision merge in memory.
    /// No network session, pairing credential or transport is created.
    private static func replicate(_ local: PocketStore, root: URL, task: UUID, passed: (String) -> Void) throws {
        let peer = try PocketStore(database: Database(url: root.appendingPathComponent("Peer.sqlite")))
        let scope: Set<String> = [WorkItem.kind, Project.kind]
        func replica(_ store: PocketStore) throws -> SyncReplica {
            try SyncReplica(databaseURL: store.database.url, deviceID: UUID(), kinds: scope) {
                try SharedRecord.validate($0, $1, $2)
            }
        }
        let a = try replica(local), b = try replica(peer)
        var agreed = Set([WorkItem.kind])
        func deliver(_ source: SyncReplica, _ target: SyncReplica) throws -> Bool {
            guard let data = try source.nextFrame(for: target.deviceID, kinds: agreed) else { return false }
            guard let ack = try target.receive(data, from: source.deviceID, kinds: agreed).acknowledgment else {
                throw DaymarkError("Missing sync acknowledgement.")
            }
            _ = try source.receive(ack, from: target.deviceID, kinds: agreed)
            return true
        }
        func exchange() throws {
            for _ in 0..<32 {
                let sent = try deliver(a, b)
                let received = try deliver(b, a)
                if !sent && !received { local.tick(); peer.tick(); return }
            }
            throw DaymarkError("Local replicas did not converge.")
        }
        try exchange()
        guard let taskOnly = peer.tasks.first(where: { $0.id == task }),
              taskOnly.projectID != nil, peer.projects.isEmpty else {
            throw DaymarkError("Expected a task without its project.")
        }
        var renamed = taskOnly
        renamed.title = "Update the foldout"
        var invalid = taskOnly
        invalid.projectID = UUID()
        try rejected({ try peer.saveTask(invalid, replacing: taskOnly) }, "unknown new project")
        try peer.saveTask(renamed, replacing: taskOnly)
        try exchange()
        try require(local.tasks.contains(renamed) && peer.projects.isEmpty, "preserve a remote-only project link")
        passed("tasks-only sync allows edits without unlinking a project and rejects a new unknown project")

        agreed = scope
        try exchange()
        let drafts = try peer.database.all(DiaryDraft.self)
        try require(peer.notes.isEmpty && peer.habits.isEmpty && peer.journal.isEmpty && drafts.isEmpty && peer.sessions.isEmpty &&
                    peer.projects.count == local.projects.count && peer.tasks.count == local.tasks.count, "selected categories")
        passed("only task and project records cross the selected sync scope")
        guard let base = peer.tasks.first(where: { $0.id == task }) else { throw DaymarkError("Missing synced task.") }
        var edited = base
        edited.title = "Review the foldout"
        try peer.saveTask(edited, replacing: base)
        try exchange()
        try require(local.tasks.contains(edited), "returning peer edit")
        try rejected({ try local.saveTask(base, replacing: base) }, "stale revision after sync")
        passed("remote edit round trip and stale local save rejection")
        var left = edited, right = edited
        left.title = "First edition"
        right.title = "Second edition"
        try local.saveTask(left, replacing: edited)
        try peer.saveTask(right, replacing: edited)
        try exchange()
        guard let conflict = try a.conflicts().first(where: { $0.recordID == task }),
              let data = conflict.alternate else { throw DaymarkError("Expected both independent edits to survive.") }
        let alternate = try Database.decoder().decode(WorkItem.self, from: data)
        try a.resolve(conflict, useAlternate: true)
        try exchange()
        try require(try a.conflicts().isEmpty && b.conflicts().isEmpty &&
                    local.tasks.contains(alternate) && peer.tasks.contains(alternate), "conflict resolution")
        passed("concurrent edits retained and reviewed resolution propagated")
    }
}
#endif
