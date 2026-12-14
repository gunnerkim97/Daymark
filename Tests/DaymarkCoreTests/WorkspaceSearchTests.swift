import XCTest
@testable import DaymarkCore

final class WorkspaceSearchTests: XCTestCase {
    func testRankedFieldAndTagSearchIsBounded() {
        let studio = Project(name: "Studio")
        var task = WorkItem(title: "Make a proof")
        task.tags = ["Korean", "사진"]
        task.steps = [Step(title: "표지 검토")]
        task.projectID = studio.id
        let note = Note(title: "Proof", body: "Studio notes")
        let more = (1...50).map { i in Note(title: "List \(i)", body: String(repeating: "x", count: 400) + " printer proof") }
        let engine = WorkspaceSearch(tasks: [task], notes: more + [note], projects: [studio])
        XCTAssertEqual(engine.matches("검토 #사").first?.id, task.id)
        XCTAssertEqual(engine.matches("studio #Kore").first?.id, task.id)
        XCTAssertEqual(engine.matches("검토 #사", only: .project).count, 0)
        XCTAssertEqual(engine.matches("proof", limit: 2).map(\.id), [note.id, task.id])
        let matches = engine.matches("printer", only: .note)
        XCTAssertEqual(matches.count, 35)
        XCTAssertTrue(matches.allSatisfy { ($0.detail?.count ?? 0) <= 121 && $0.detail?.contains("printer") == true })
        XCTAssertTrue(engine.matches("   ").isEmpty)
    }

    func testMilestoneCarriesDateAndParentAndCanBeScoped() {
        var project = Project(name: "Studio")
        let milestone = RoadmapMilestone(title: "Handoff", day: Date())
        project.milestones = [milestone]
        let result = WorkspaceSearch(projects: [project]).matches("Studio handoff", only: .milestone).first
        XCTAssertEqual(result?.day, milestone.day)
        XCTAssertEqual(result?.projectID, project.id)
        XCTAssertEqual(result?.kind, .milestone)
        project.archived = true
        XCTAssertTrue(WorkspaceSearch(projects: [project]).matches("Handoff").isEmpty)
    }
}
