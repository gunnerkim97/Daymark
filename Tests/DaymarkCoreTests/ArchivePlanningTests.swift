import XCTest
@testable import DaymarkCore

final class ArchivePlanningTests: XCTestCase {
    private func store() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("작업 # \(UUID())")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("Daymark.sqlite"))
    }

    private func date(_ value: String = "2028-02-29") throws -> Date {
        try XCTUnwrap(TaskCapture.date(value, calendar: Calendar(identifier: .gregorian)))
    }

    private func fill(_ db: Database) throws {
        let project = Project(name: "표지 디자인")
        var task = WorkItem(title: "Open the proof")
        task.projectID = project.id
        task.day = try date()
        task.minute = 600
        task.reminder = 20
        try db.save(project)
        try db.storeTask(task)
        var rule = TaskViewRule(name: "Proofs")
        rule.projectID = project.id
        rule.state = .ready
        rule.maxMinutes = 40
        try TaskViewStore(database: db).save(rule)
        let template = TriageTemplate(name: "출고", tasks: [task])
        try Triage(database: db).saveTemplate(template)
        var hours = WorkHours()
        hours.week[2].breaks = [WorkHoursBreak(start: 660, end: 690, title: "Walk")]
        hours.exceptions = [WorkHoursException(date: try date(), hours: WorkHoursDay(working: false))]
        try hours.save(replacing: nil, in: db)
        let plan = BriefPlan(day: try date())
        var selected = plan
        selected.taskIDs = [task.id]
        selected.intention = "Share a proof"
        selected.reviewed = ["private-acknowledgment"]
        _ = try selected.save(in: db, replacing: plan)
        var empty = BriefPlan(day: try date("2028-02-28"))
        empty.reviewed = ["only-acknowledgment"]
        try db.save(empty)
    }

    func testPortableProjectOmitsRunIDWithoutClearingLocalProvenance() throws {
        let original = try store(), destination = try store()
        let localRun = UUID()
        var project = Project(name: "Print run")
        project.sourceRunID = localRun
        try original.save(project)
        let data = try ArchiveIO.export(.json, from: original)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains(localRun.uuidString))
        XCTAssertFalse(json.contains("sourceRunID"))
        let same = try ArchiveIO.preview(data, format: .json, in: original)
        XCTAssertEqual(same.additions, 0)
        XCTAssertEqual(same.conflicts.count, 0)
        var prior = ArchiveContent()
        project.sourceRunID = UUID()
        prior.projects = [project]
        prior.tasks = [WorkItem(title: "Follow up")]
        let legacy = try Database.encoder().encode(prior)
        let returning = try ArchiveIO.preview(legacy, format: .json, in: original)
        XCTAssertEqual(returning.additions, 1)
        XCTAssertEqual(returning.ignoredRunLinks, 1)
        XCTAssertEqual(returning.conflicts.count, 0)
        try returning.merge()
        XCTAssertEqual(try original.get(Project.self, id: project.id)?.sourceRunID, localRun)
        let fresh = try ArchiveIO.preview(legacy, format: .json, in: destination)
        XCTAssertEqual(fresh.ignoredRunLinks, 1)
        try fresh.merge()
        XCTAssertNil(try XCTUnwrap(destination.get(Project.self, id: project.id)).sourceRunID)
        let backup = original.url.deletingLastPathComponent().appendingPathComponent("Complete.sqlite")
        try original.backup(to: backup)
        let complete = try ArchiveBackup.decode(Data(contentsOf: backup))
        XCTAssertEqual(complete.projects.first?.sourceRunID, localRun)
        let restored = try store()
        let recovery = try ArchiveIO.preview(file: backup, format: .sqlite, in: restored)
        XCTAssertEqual(recovery.ignoredRunLinks, 1)
        try recovery.merge()
        XCTAssertNil(try XCTUnwrap(restored.get(Project.self, id: project.id)).sourceRunID)
        XCTAssertEqual(try original.get(Project.self, id: project.id)?.sourceRunID, localRun)
    }

    func testDecisionSourcesAndRevisionLinksAreCountedOnce() throws {
        let source = try store(), target = try store()
        let evidence = Note(title: "Source", body: "A draft")
        var note = Note(title: "Print", body: "Ready for tomorrow")
        note.links = [evidence.id]
        note.decision = DecisionRecord(topic: "Print run", seriesID: note.id, number: 1, previousID: nil,
                                       replacedBy: UUID(), retired: false, sources: [.init(evidence)],
                                       reviewOn: CivilDay(wrappedValue: try date()))
        try source.save(note)
        let snapshot = try ArchiveIO.workspace(in: source)
        XCTAssertEqual(snapshot.unresolvedLinks(in: [.notes]), 2)
        try target.save(evidence)
        let preview = try ArchiveIO.preview(snapshot.data(sections: [.notes]), format: .json, in: target)
        XCTAssertEqual(preview.unresolvedLinks(in: [.notes]), 1)
        try preview.merge()
        let restored = try XCTUnwrap(target.get(Note.self, id: note.id))
        XCTAssertEqual(restored.decision, note.decision)
        XCTAssertEqual(DecisionIndex(notes: [restored, evidence]).state(of: restored), .unresolved)
    }

    func testCSVKeepsLinkWithoutExposingDisabledProjectName() throws {
        let source = try store(), target = try store()
        try fill(source)
        let bytes = try ArchiveIO.taskCSV(from: source, includeProjectNames: false)
        XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("표지 디자인"))
        let plan = try ArchiveIO.preview(bytes, format: .csv, in: target)
        XCTAssertEqual(plan.additions, 1)
        XCTAssertEqual(plan.unresolvedLinks(in: [.tasks]), 1)
        try plan.merge()
        XCTAssertTrue(try target.all(Project.self).isEmpty)
        XCTAssertEqual(try target.all(WorkItem.self).first?.projectID, try source.all(Project.self).first?.id)
    }

    func testFourPlanningSectionsRoundTripAndLegacyDecoding() throws {
        let db = try store()
        try fill(db)
        let bytes = try ArchiveIO.export(.json, from: db)
        let text = String(decoding: bytes, as: UTF8.self)
        XCTAssertFalse(text.contains("acknowledgment"))
        let target = try store()
        let preview = try ArchiveIO.preview(bytes, format: .json, in: target)
        XCTAssertEqual(preview.additions, 6)
        XCTAssertEqual(preview.reminderCount, 1)
        XCTAssertEqual(preview.unresolvedLinks(in: [.briefings, .views]), 2)
        XCTAssertEqual(preview.missingSections(in: [.briefings, .views]), [.projects, .tasks])
        try preview.merge()
        XCTAssertEqual(try target.all(TaskViewRule.self), try db.all(TaskViewRule.self))
        XCTAssertEqual(try target.all(TriageTemplate.self), try db.all(TriageTemplate.self))
        XCTAssertEqual(try target.all(WorkHours.self), try db.all(WorkHours.self))
        let briefs = try target.all(BriefPlan.self)
        XCTAssertEqual(briefs.count, 1)
        let imported = try XCTUnwrap(briefs.first)
        XCTAssertTrue(imported.reviewed.isEmpty)
        XCTAssertEqual(imported.dayKey, "2028-02-29")
        XCTAssertEqual(imported.intention, "Share a proof")
        XCTAssertEqual(imported.taskIDs, try db.all(WorkItem.self).map(\.id))
        var updated = imported
        updated.reviewed.append("local-acknowledgment")
        _ = try updated.save(in: target, replacing: imported)
        let same = try ArchiveIO.preview(bytes, format: .json, in: target)
        XCTAssertEqual(same.additions, 0)
        XCTAssertEqual(same.conflicts.count, 0)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for key in ["taskViews", "taskTemplates", "workingHours", "briefings"] { legacy[key] = nil }
        let old = try ArchiveIO.preview(JSONSerialization.data(withJSONObject: legacy), format: .json, in: store())
        XCTAssertEqual(old.additions, 2)
        legacy["tasks"] = nil
        XCTAssertThrowsError(try ArchiveIO.preview(JSONSerialization.data(withJSONObject: legacy), format: .json, in: store()))
    }

    func testWorkspaceExportFreezesRecordSelectionAndSupportsStagedRecovery() throws {
        let db = try store(), target = try store()
        try fill(db)
        let export = try ArchiveIO.workspace(in: db)
        try db.save(Note(title: "Later text"))
        try db.save(Project(name: "Another project"))
        XCTAssertEqual(export.counts[.briefings], 1)
        XCTAssertEqual(export.unresolvedLinks(in: [.briefings, .views]), 2)
        XCTAssertEqual(export.missingSections(in: [.briefings, .views]), [.projects, .tasks])
        XCTAssertThrowsError(try export.data(sections: []))
        let partial = try export.data(sections: [.views, .briefings])
        let text = String(decoding: partial, as: UTF8.self)
        XCTAssertFalse(text.contains("Open the proof"))
        XCTAssertFalse(text.contains("표지 디자인"))
        let first = try ArchiveIO.preview(partial, format: .json, in: target)
        XCTAssertEqual(first.additions, 2)
        XCTAssertEqual(first.unresolvedLinks(in: Set(ArchiveSection.allCases)), 2)
        XCTAssertEqual(first.missingSections(in: Set(ArchiveSection.allCases)), [])
        try first.merge()
        let rule = try XCTUnwrap(target.all(TaskViewRule.self).first)
        XCTAssertNotNil(rule.issue(projects: []))
        let rest = try ArchiveIO.preview(export.data(), format: .json, in: target)
        XCTAssertEqual(rest.additions, 4)
        try rest.merge(restoreReminders: false)
        XCTAssertEqual(try target.all(Project.self).count, 1)
        XCTAssertEqual(try target.all(Note.self).count, 0)
        let tasks = try target.all(WorkItem.self)
        XCTAssertNil(tasks.first?.reminder)
        XCTAssertEqual(try rule.filter(tasks, projects: target.all(Project.self)), tasks)
    }

    func testBackupConflictsRespectLocalWorkingHoursBriefingsAndNames() throws {
        let db = try store(), target = try store()
        try fill(db)
        let hours = WorkHours(start: 420, end: 930)
        try hours.save(replacing: nil, in: target)
        let local = try TaskViewStore(database: target).save(TaskViewRule(name: "PROOFS"))
        let original = BriefPlan(day: try date())
        var draft = original
        draft.intention = "Keep local commitment"
        let localPlan = try draft.save(in: target, replacing: original)
        let file = db.url.deletingLastPathComponent().appendingPathComponent("Backup.sqlite")
        try db.backup(to: file)
        let preview = try ArchiveIO.preview(file: file, format: .sqlite, in: target)
        XCTAssertEqual(preview.additions, 3)
        XCTAssertEqual(Set(preview.conflicts.map(\.section)), [.views, .briefings, .hours])
        try preview.merge()
        XCTAssertEqual(try target.all(WorkHours.self), [hours])
        XCTAssertEqual(try target.all(TaskViewRule.self), [local])
        XCTAssertEqual(try target.all(BriefPlan.self), [localPlan])
        XCTAssertEqual(try target.all(TriageTemplate.self), try db.all(TriageTemplate.self))
        let restored = try store()
        try ArchiveIO.preview(file: file, format: .sqlite, in: restored).merge()
        XCTAssertEqual(try restored.all(BriefPlan.self).count, 1)
        XCTAssertEqual(try restored.all(BriefPlan.self).first?.reviewed, [])
        XCTAssertEqual(try restored.all(TaskViewRule.self), try db.all(TaskViewRule.self))
        XCTAssertEqual(try restored.all(WorkHours.self), try db.all(WorkHours.self))
    }

    func testMalformedPlanningRecordsFailBeforeAnyWrites() throws {
        let db = try store(), target = try store()
        try fill(db)
        let data = try ArchiveIO.export(.json, from: db)
        let base = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        func invalid(_ key: String, _ field: String, _ value: Any) throws {
            var content = base
            var rows = try XCTUnwrap(content[key] as? [[String: Any]])
            rows[0][field] = value
            content[key] = rows
            let corrupt = try JSONSerialization.data(withJSONObject: content)
            XCTAssertThrowsError(try ArchiveIO.preview(corrupt, format: .json, in: target))
        }
        try invalid("briefings", "dayKey", "2028-02-30")
        try invalid("briefings", "dayKey", "2028-03-01")
        try invalid("briefings", "intention", String(repeating: "x", count: 241))
        let id = UUID().uuidString
        try invalid("briefings", "taskIDs", [id, id])
        try invalid("workingHours", "week", [])
        try invalid("workingHours", "id", id)
        try invalid("taskTemplates", "rows", [])
        try invalid("taskViews", "id", TaskViewRule.starters[0].id.uuidString)
        try invalid("taskViews", "name", "\n")
        try invalid("taskViews", "maxMinutes", -5)
        try invalid("taskViews", "unassigned", true)
        XCTAssertTrue(try target.all(WorkItem.self).isEmpty)
        XCTAssertTrue(try target.all(TaskViewRule.self).isEmpty)
    }

    func testBriefingsAndExceptionsStayOnLocalDaysAcrossTimeZones() throws {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "Asia/Seoul"))
        let db = try store()
        try fill(db)
        let data = try ArchiveIO.export(.json, from: db)
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let target = try store()
        try ArchiveIO.preview(data, format: .json, in: target).merge()
        let key = BriefPlan(day: try date())
        let plan = try XCTUnwrap(target.get(BriefPlan.self, id: key.id))
        XCTAssertEqual(plan.dayKey, key.dayKey)
        let hours = try XCTUnwrap(target.all(WorkHours.self).first)
        XCTAssertEqual(hours.exceptions.first?.date, try date())
        XCTAssertFalse(hours.hours(on: try date()).working)
    }
}
