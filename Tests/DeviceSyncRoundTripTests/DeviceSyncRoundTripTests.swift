import Foundation
import XCTest
import DaymarkCore
@testable import DaymarkSync

/// Run via scripts/check-device-sync.sh alongside the app's SharedRecord validator.
/// Exercise the same JSON encoders, record transactions and projections the UI uses.
final class DeviceSyncRoundTripTests: XCTestCase {
    private final class Device {
        let database: Database
        let session: SyncSession
        private let observations: Observations
        var status: SyncStatus { observations.latest }

        private final class Observations: @unchecked Sendable {
            private let lock = NSLock()
            private var value = SyncStatus()
            var latest: SyncStatus { lock.withLock { value } }
            func accept(_ next: SyncStatus) { lock.withLock { value = next } }
        }

        init(at directory: URL, scope: Set<String>) throws {
            let id = UUID()
            database = try Database(url: directory.appendingPathComponent(id.uuidString + ".sqlite"))
            let updates = Observations()
            observations = updates
            session = try SyncSession(databaseURL: database.url, deviceID: id, kinds: scope, loopbackOnly: true,
                                      validate: { try SharedRecord.validate($0, $1, $2) },
                                      update: { updates.accept($0) })
        }
    }

    private func devices(phoneScope: Set<String> = SyncReplica.supportedKinds) throws -> [Device] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let scopes = [SyncReplica.supportedKinds, phoneScope, SyncReplica.supportedKinds]
        let devices = try scopes.map { try Device(at: directory, scope: $0) }
        addTeardownBlock {
            devices.forEach { $0.session.stop() }
            try FileManager.default.removeItem(at: directory)
        }
        return devices
    }

    private func eventually(_ description: String, _ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(12)
        repeat {
            if try condition() { return }
            Thread.sleep(forTimeInterval: 0.03)
        } while Date() < deadline
        throw DaymarkError(description)
    }

    private func connect(_ devices: [Device]) throws {
        let invitation = try SyncInvitation.create().export()
        let links = devices.map(\.session.transport)
        for device in devices {
            try device.session.start(SyncInvitation(paste: invitation))
        }
        try eventually("Local test listeners failed to start.") {
            links.allSatisfy { $0.loopbackRecord != nil }
        }
        let addresses = try links.map { try XCTUnwrap($0.loopbackRecord) }
        links.forEach { $0.discoverLoopback(addresses) }
        try eventually("The three devices failed to form a mesh.") {
            devices.allSatisfy { $0.status.peerCount == devices.count - 1 }
        }
    }

    func testRecurringCompletionCarriesProjectChecklistAndTaggedHabitAcrossThreeWorkspaces() throws {
        let peers = try devices()
        let mac = peers[0].database, phone = peers[1].database, tablet = peers[2].database
        let day = try XCTUnwrap(DiaryDay.date("2025-11-02"))
        let finish = try XCTUnwrap(Calendar.current.date(bySettingHour: 15, minute: 12, second: 0, of: day))
        var project = Project(name: "한강 탐사")
        var item = WorkItem(title: "Riverside interview 원고 검토")
        item.projectID = project.id
        item.day = day
        item.minute = 14 * 60
        item.duration = 45
        item.reminder = 15
        item.steps = [Step(title: "Check the captions"), Step(title: "교정")]
        item.steps[0].isDone = true
        item.repetition = .daily
        item.tags = ["FIELDWORK", "기록"]
        project.milestones = [RoadmapMilestone(title: "Proof", day: day, taskID: item.id)]
        var note = Note(title: "현장 기록", body: "South bank\n다음 원고를 확인해요.")
        note.taskID = item.id
        let habit = Habit(title: "Finish a field task", measure: .tasks, tag: "fieldwork", goal: .init(from: day))
        try mac.transaction {
            try mac.save(project)
            try mac.storeTask(item)
            try mac.save(note)
            try HabitService(database: mac).replace(nil, with: habit)
        }
        // Read back through the canonical ISO-8601 representation before comparing timestamps.
        let saved = try XCTUnwrap(mac.get(WorkItem.self, id: item.id))
        try connect(peers)
        try eventually("The initial schedule and linked records failed to reach both devices.") {
            try [phone, tablet].allSatisfy { db in
                try db.get(WorkItem.self, id: item.id) == saved &&
                    db.get(Project.self, id: project.id)?.milestones == project.milestones &&
                    db.get(Note.self, id: note.id)?.body == note.body &&
                    db.get(Habit.self, id: habit.id) == habit
            }
        }
        let first = try phone.setCompleted(item.id, done: true, at: finish)
        let nextID = try XCTUnwrap(first.nextID)
        try eventually("A phone completion should create the next occurrence everywhere.") {
            try peers.allSatisfy { peer in
                try peer.database.get(WorkItem.self, id: item.id) == first &&
                    peer.database.get(WorkItem.self, id: nextID) != nil
            }
        }
        _ = try tablet.setCompleted(item.id, done: false, at: finish.addingTimeInterval(30))
        let second = try tablet.setCompleted(item.id, done: true, at: finish.addingTimeInterval(60))
        XCTAssertEqual(second.nextID, nextID)
        try eventually("The tablet's second completion should converge.") {
            try peers.allSatisfy { try $0.database.get(WorkItem.self, id: item.id) == second }
        }
        for peer in peers {
            let db = peer.database
            let tasks = try db.all(WorkItem.self)
            let next = try XCTUnwrap(tasks.first { $0.id == nextID })
            XCTAssertEqual(tasks.count, 2)
            XCTAssertEqual(next.day.map { DiaryDay.key($0) }, "2025-11-03")
            XCTAssertEqual(next.minute, item.minute)
            XCTAssertEqual(next.reminder, item.reminder)
            XCTAssertEqual(next.projectID, project.id)
            XCTAssertEqual(next.steps.map(\.title), item.steps.map(\.title))
            XCTAssertTrue(next.steps.allSatisfy { !$0.isDone })
            XCTAssertEqual(try db.get(Note.self, id: note.id)?.taskID, item.id)
            let history = try HabitHistory(habits: db.all(Habit.self), now: finish.addingTimeInterval(90), days: 1, tasks: tasks)
            XCTAssertEqual(history.completed, 1)
            XCTAssertEqual(history.rows.first?.current.recordIDs, [item.id])
            XCTAssertTrue(peer.status.conflicts.isEmpty)
            XCTAssertNil(peer.status.problem)
        }
    }

    func testPrivateDiaryRevisionAndManualHabitKeepDraftsAndFocusLocal() throws {
        let peers = try devices(phoneScope: ["task", "project"])
        let mac = peers[0].database, phone = peers[1].database, tablet = peers[2].database
        let day = try XCTUnwrap(DiaryDay.date("2025-03-09"))
        var task = WorkItem(title: "계획 초안")
        task.day = day
        try mac.storeTask(task)
        let moment = try XCTUnwrap(DiaryMoment(task: task))
        var entry = DiaryEntry(day: day)
        entry.title = "Planning day"
        try entry.append(moment.statement, sources: [moment.link])
        let saved = try DiaryDraft(entry).commit(in: mac)
        var local = DiaryDraft(saved)
        try local.entry.append("Unpublished paragraph", sources: [])
        local = try local.checkpoint(in: mac)
        try mac.save(FocusSession(task: task, minutes: 10, now: day))
        let habit = try Habit(title: "Read", unit: "pages", goal: .init(from: day, target: 2))
            .recording(day: day, amount: 1)
        try HabitService(database: mac).replace(nil, with: habit)
        try connect(peers)
        try eventually("Allowed saved entries and check-ins should arrive on the tablet.") {
            try tablet.get(DiaryEntry.self, id: saved.id) == saved &&
                tablet.get(Habit.self, id: habit.id) == habit &&
                tablet.get(WorkItem.self, id: task.id) != nil && phone.get(WorkItem.self, id: task.id) != nil
        }
        XCTAssertTrue(try moment.matchesCurrent(in: tablet))
        let next = try habit.recording(day: day, amount: 2)
        try HabitService(database: tablet).replace(habit, with: next)
        var edit = DiaryDraft(saved)
        edit.entry.title = "계획 돌아보기"
        let published = try edit.commit(in: tablet)
        try eventually("A tablet edit should update the saved version on the Mac.") {
            try mac.get(DiaryEntry.self, id: saved.id) == published && mac.get(Habit.self, id: habit.id) == next
        }
        XCTAssertThrowsError(try local.commit(in: mac))
        XCTAssertEqual(try mac.get(DiaryDraft.self, id: local.id), local)
        XCTAssertThrowsError(try HabitService(database: mac).replace(habit, with: nil))
        XCTAssertTrue(try tablet.all(DiaryDraft.self).isEmpty)
        XCTAssertTrue(try tablet.all(FocusSession.self).isEmpty)
        XCTAssertTrue(try phone.all(DiaryEntry.self).isEmpty)
        XCTAssertTrue(try phone.all(Habit.self).isEmpty)
        XCTAssertEqual(peers[1].status.sharedKinds, ["task", "project"])

        let merged = try local.resolving(against: published, combine: true).commit(in: mac)
        try eventually("An explicitly merged diary entry should reach the tablet.") {
            try tablet.get(DiaryEntry.self, id: merged.id) == merged
        }
        XCTAssertTrue(merged.text.contains("Unpublished paragraph"))
        XCTAssertEqual(merged.links, [moment.link])
        XCTAssertNil(try mac.get(DiaryDraft.self, id: local.id))
        XCTAssertTrue(try phone.all(DiaryEntry.self).isEmpty)
        XCTAssertTrue(peers.allSatisfy { $0.status.conflicts.isEmpty && $0.status.problem == nil })
    }

    func testProductionValidatorRejectsIdentityMismatchesInvalidTimesAndPrivateKinds() throws {
        XCTAssertEqual(Set(SharedRecord.allCases.map(\.rawValue)), SyncReplica.supportedKinds)
        let task = WorkItem(title: "Document handoff")
        let encoded = try Database.encoder().encode(task)
        XCTAssertNoThrow(try SharedRecord.validate(WorkItem.kind, task.id, encoded))
        XCTAssertThrowsError(try SharedRecord.validate(WorkItem.kind, UUID(), encoded))
        var invalid = task
        invalid.minute = 1440
        XCTAssertThrowsError(try SharedRecord.validate(WorkItem.kind, task.id, Database.encoder().encode(invalid)))
        let draft = DiaryDraft(DiaryEntry(day: Date()))
        XCTAssertThrowsError(try SharedRecord.validate(DiaryDraft.kind, draft.id, Database.encoder().encode(draft)))
        let session = FocusSession(minutes: 5)
        XCTAssertThrowsError(try SharedRecord.validate(FocusSession.kind, session.id, Database.encoder().encode(session)))
    }

    func testReminderOffsetsAcceptCustomMinutesAndRejectOutOfRangePeers() throws {
        var task = WorkItem(title: "발표 준비")
        for offset: Int? in [nil, 0, 37, 10_080] {
            task.reminder = offset
            try SharedRecord.validate(WorkItem.kind, task.id, Database.encoder().encode(task))
        }
        for offset in [-1, 10_081, Int.max, Int.min] {
            task.reminder = offset
            let bytes = try Database.encoder().encode(task)
            XCTAssertThrowsError(try SharedRecord.validate(WorkItem.kind, task.id, bytes))
        }
    }
}
