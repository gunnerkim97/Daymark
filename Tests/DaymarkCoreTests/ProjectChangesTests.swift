import XCTest
@testable import DaymarkCore

final class ProjectChangesTests: XCTestCase {
    private func database() throws -> Database {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return try Database(url: directory.appendingPathComponent("Projects.sqlite"))
    }

    func testParallelDescriptionNameAndMilestoneEditsMerge() throws {
        let db = try database()
        let original = Project(name: "Spring")
        try db.updateProject(original, replacing: nil)
        let milestone = RoadmapMilestone(title: "Sign off", day: Date())
        try RoadmapService(database: db).save(milestone, in: original)
        var client = original
        client.name = " Summer "
        try db.updateProject(client, replacing: original)
        var draft = original
        draft.details = "A quarterly review"
        let result = try db.updateProject(draft, replacing: original)
        XCTAssertEqual(result.name, "Summer")
        XCTAssertEqual(result.details, "A quarterly review")
        XCTAssertEqual(result.milestones?.first?.id, milestone.id)
        draft.name = "Fall"
        XCTAssertThrowsError(try db.updateProject(draft, replacing: original))
        XCTAssertEqual(try db.get(Project.self, id: result.id), result)
    }

    func testDeletionProtectsMilestonesAndKeepsLiveTaskEdits() throws {
        let db = try database()
        let original = try db.updateProject(Project(name: "Review"), replacing: nil)
        var task = WorkItem(title: "First draft")
        task.projectID = original.id
        try db.storeTask(task)
        let point = RoadmapMilestone(title: "Sign off", day: Date(), taskID: task.id)
        let changed = try RoadmapService(database: db).save(point, in: original)
        XCTAssertThrowsError(try db.removeProject(original))
        XCTAssertEqual(try db.get(WorkItem.self, id: task.id)?.projectID, original.id)
        task.notes = "A later edit"
        try db.storeTask(task)
        try db.removeProject(changed)
        let remaining = try XCTUnwrap(db.get(WorkItem.self, id: task.id))
        XCTAssertNil(remaining.projectID)
        XCTAssertEqual(remaining.notes, "A later edit")
        XCTAssertThrowsError(try db.updateProject(changed, replacing: original))
    }
}
