import XCTest
@testable import DaymarkCore

final class ProjectPlanTests: XCTestCase {
    private func database() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("project.sqlite"))
    }

    private var outline: String {
        """
        - 표지 정리 [25분]
        2. Record the interview [45m]
        - [ ] Prepare the spread [50m] [after 2, 1]
        - Check print [after 3]
        """
    }

    private func draft(_ name: String = "Field journal") throws -> ProjectPlan {
        var result = try ProjectPlanOutline.read(outline, name: name)
        result.tasks[2].milestone = TaskCapture.date("2027-03-14")
        return result
    }

    private func source() throws -> AgentRun {
        let request = try ProjectPlanOutline.request(for: "Field journal")
        var run = AgentRun(title: "Planner", agent: "Private model", provider: .geminiCLI, request: request)
        run.status = .completed
        run.output = "Surrounding text\n" + outline + "\nOmit this.\n"
        return run
    }

    func testNaturalListAndLinkPreservingChanges() throws {
        var proposal = try draft()
        let review = try proposal.reviewed()
        XCTAssertEqual(review.rows.map(\.title), ["표지 정리","Record the interview","Prepare the spread","Check print"])
        XCTAssertEqual(review.rows.map(\.minutes), [25,45,50,30])
        XCTAssertEqual(review.rows.map(\.after), [[],[],[1,2],[3]])
        XCTAssertEqual(review.totalMinutes, 150)
        XCTAssertEqual(review.readyCount, 2)
        XCTAssertEqual(review.linkCount, 3)
        XCTAssertEqual(review.milestoneCount, 1)
        XCTAssertTrue(proposal.canSwap(0,1))
        XCTAssertFalse(proposal.canSwap(1,2))
        proposal.tasks.swapAt(0,1)
        proposal.remove(proposal.tasks[0].id)
        XCTAssertEqual(try proposal.reviewed().rows.map(\.after), [[],[1],[2]])
    }

    func testLiteralTitlesAndMalformedMetadataNeverGuessDatesOrLinks() throws {
        let title = "Tomorrow 오후 2시 #tag +Other [45m] [after 1]"
        let exact = try ProjectPlanOutline.read(title, name: "One", literal: true)
        XCTAssertEqual(exact.tasks.first?.title, title)
        XCTAssertEqual(exact.tasks.first?.minutes, 30)
        XCTAssertTrue(exact.tasks[0].after.isEmpty)
        for bad in ["Title [after 1]", "Title [after 1,2]", "Task\nTitle [after 1,1]", "Task [1441m]",
                    "Task [-1m]", "Task [0m]", "- [x] Done", "Title [after X]", "A [after 2] [40m]", "[30m]",
                    "", "First\nSecond [after 1,]", String(repeating: "Row\n", count: 25)] {
            XCTAssertThrowsError(try ProjectPlanOutline.read(bad, name: "Bad"))
        }
        var invalid = try draft()
        invalid.tasks[0].after.insert(invalid.tasks[1].id)
        XCTAssertThrowsError(try invalid.reviewed())
        invalid = try draft()
        invalid.tasks[3].title = invalid.tasks[0].title
        XCTAssertThrowsError(try invalid.reviewed())
    }

    func testProposalIsReadOnlyAndCommitCreatesVerifiableRoadmap() throws {
        let db = try database()
        let store = ProjectPlanService(database: db)
        let proposal = try store.preview(draft())
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
        let result = try store.apply(proposal)
        let project = result.project
        XCTAssertEqual(try db.get(Project.self, id: project.id), project)
        XCTAssertTrue(result.tasks.allSatisfy { $0.projectID == project.id && $0.day == nil && $0.deadline == nil })
        XCTAssertEqual(project.milestones?.first?.taskID, result.tasks[2].id)
        XCTAssertEqual(project.milestones?.first?.day, TaskCapture.date("2027-03-14"))
        XCTAssertEqual(result.tasks[2].waitsFor, [result.tasks[0].id, result.tasks[1].id])
        XCTAssertEqual(result.tasks[3].waitsFor, [result.tasks[2].id])
        XCTAssertEqual(try db.all(WorkItem.self).map(\.id), result.tasks.map(\.id))
        let graph = TaskDependencies(result.tasks)
        XCTAssertTrue(graph.blocked(result.tasks[2]))
        try graph.checkForCycles()
        XCTAssertThrowsError(try store.apply(proposal))
        XCTAssertThrowsError(try store.preview(draft("field journal")))
        let other = try Database(url: db.url)
        try ProjectPlanService(database: other).undo(result)
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }

    func testUndoProtectsNewReferencesAndRollsBackAllDeletedRows() throws {
        let db = try database()
        let store = ProjectPlanService(database: db)
        let result = try store.apply(store.preview(draft()))
        var linked = WorkItem(title: "External")
        linked.waitsFor = [result.tasks[1].id]
        try db.storeTask(linked)
        XCTAssertThrowsError(try store.undo(result))
        XCTAssertEqual(try db.get(Project.self, id: result.project.id), result.project)
        XCTAssertEqual(try db.all(WorkItem.self).count, 5)
        try db.delete(WorkItem.self, id: linked.id)
        var note = Note(title: "Related")
        note.taskID = result.tasks[0].id
        try db.save(note)
        XCTAssertThrowsError(try store.undo(result))
        try db.delete(Note.self, id: note.id)
        var rule = TaskViewRule(name: "Saved view")
        rule.projectID = result.project.id
        try db.save(rule)
        XCTAssertThrowsError(try store.undo(result))
        try db.delete(TaskViewRule.self, id: rule.id)
        linked.projectID = result.project.id
        linked.waitsFor = []
        try db.storeTask(linked)
        XCTAssertThrowsError(try store.undo(result))
        try db.delete(WorkItem.self, id: linked.id)
        var adjusted = result.tasks[0]
        adjusted.duration += 1
        try db.storeTask(adjusted)
        XCTAssertThrowsError(try store.undo(result))
        XCTAssertEqual(try db.get(WorkItem.self, id: adjusted.id)?.duration, adjusted.duration)
        XCTAssertEqual(try db.all(WorkItem.self).count, 4)
    }

    func testCompletedSourceIsReviewedAndLinkRemainsOptional() throws {
        let db = try database()
        let store = ProjectPlanService(database: db)
        var run = try source()
        try db.save(run)
        let seed = ProjectPlanOutline.seed(from: run)
        XCTAssertEqual(seed.name, "Field journal")
        XCTAssertEqual(seed.outline, outline)
        XCTAssertNotNil(seed.message)
        var plan = try ProjectPlanOutline.read(seed.outline, name: seed.name)
        try plan.attach(run)
        let detached = try store.preview(plan)
        XCTAssertNil(detached.review.sourceRunID)
        let local = try store.apply(detached)
        XCTAssertNil(local.project.sourceRunID)
        try store.undo(local)
        plan.linkSource = true
        let attached = try store.apply(store.preview(plan))
        XCTAssertEqual(attached.project.sourceRunID, run.id)
        XCTAssertEqual(attached.project.details, "")
        try store.undo(attached)
        let stale = try store.preview(plan)
        run.output += "Changed"
        try db.save(run)
        XCTAssertThrowsError(try store.apply(stale))
        XCTAssertTrue(try db.all(Project.self).isEmpty)
        run.status = .running
        XCTAssertThrowsError(try plan.attach(run))
        XCTAssertThrowsError(try ProjectPlanOutline.request(for: ""))
        XCTAssertThrowsError(try ProjectPlanOutline.request(for: "Do this\nthen more"))
    }

    func testJSONKeepsMilestoneWhileRunIDAndAnswerRemainLocal() throws {
        let sourceDB = try database()
        let run = try source()
        try sourceDB.save(run)
        var plan = try draft()
        try plan.attach(run)
        plan.linkSource = true
        let store = ProjectPlanService(database: sourceDB)
        let receipt = try store.apply(store.preview(plan))
        let data = try ArchiveIO.export(.json, from: sourceDB)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("Surrounding text"))
        XCTAssertFalse(text.contains("Private model"))
        XCTAssertFalse(text.contains("Project goal"))
        let restored = try database()
        try ArchiveIO.preview(data, format: .json, in: restored).merge()
        XCTAssertTrue(try restored.all(AgentRun.self).isEmpty)
        let project = try restored.get(Project.self, id: receipt.project.id)
        XCTAssertNil(project?.sourceRunID)
        XCTAssertFalse(text.contains(run.id.uuidString))
        XCTAssertEqual(try sourceDB.get(Project.self, id: receipt.project.id)?.sourceRunID, run.id)
        XCTAssertEqual(project?.milestones?.first?.day, TaskCapture.date("2027-03-14"))
        XCTAssertEqual(project?.milestones?.first?.taskID, receipt.tasks[2].id)
        let retrieved = try restored.get(WorkItem.self, id: receipt.tasks[2].id)
        XCTAssertEqual(retrieved?.waitsFor, [receipt.tasks[0].id, receipt.tasks[1].id])
    }

    func testExtractionBoundsAndGuardedReview() throws {
        var run = try source()
        run.output = String(repeating: "- proposed action\n", count: ProjectPlan.limit + 1)
        let seed = ProjectPlanOutline.seed(from: run)
        XCTAssertEqual(seed.outline.split(separator: "\n").count, ProjectPlan.limit)
        XCTAssertNotNil(seed.message)
        run.output = String(repeating: "a", count: ProjectPlanOutline.byteLimit + 1)
        XCTAssertTrue(ProjectPlanOutline.seed(from: run).outline.isEmpty)
        XCTAssertThrowsError(try ProjectPlanOutline.read(run.output, name: "Too large"))
        let request = try ProjectPlanOutline.request(for: "Edit a draft")
        XCTAssertEqual(request.role, .planner)
        XCTAssertNil(request.profileID)
        XCTAssertNil(request.taskID)
        XCTAssertNil(request.parentRunID)
        XCTAssertTrue(request.noteIDs.isEmpty)
        var invalid = try draft()
        invalid.linkSource = true
        XCTAssertThrowsError(try invalid.reviewed())
        invalid = try draft()
        invalid.tasks[0].title = "Title\u{202e}hidden"
        XCTAssertThrowsError(try invalid.reviewed())
        invalid = try draft()
        invalid.tasks[0].minutes = 0
        XCTAssertThrowsError(try invalid.reviewed())
        invalid = try draft()
        invalid.tasks[0].after = [UUID()]
        XCTAssertThrowsError(try invalid.reviewed())
    }

    func testRaceAtApplyNeverLeavesAnOrphanedTask() throws {
        let db = try database()
        let peer = try Database(url: db.url)
        let store = ProjectPlanService(database: db)
        let preview = try store.preview(draft())
        try peer.save(Project(name: preview.review.name))
        XCTAssertThrowsError(try store.apply(preview))
        XCTAssertTrue(try db.all(WorkItem.self).isEmpty)
    }
}
