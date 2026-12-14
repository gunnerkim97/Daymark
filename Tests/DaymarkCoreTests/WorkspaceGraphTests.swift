import XCTest
@testable import DaymarkCore

final class WorkspaceGraphTests: XCTestCase {
    func testSameIDTwoKindsAndDisabledNodesCannotBridge() throws {
        var project = Project(name: "Field journal")
        let key = UUID()
        project.id = key
        var task = WorkItem(title: "Edit")
        task.id = key
        task.projectID = key
        var note = Note(title: "Proof")
        note.taskID = key
        let full = WorkspaceGraph(.init(tasks: [task], projects: [project], notes: [note]))
        let start = WorkReference(.project, key), goal = WorkReference(.note, note.id)
        let route = try XCTUnwrap(full.route(from: start, to: goal))
        XCTAssertEqual(route.count, 2)
        XCTAssertEqual(route.vertices.map(\.kind), [.project, .task, .note])
        XCTAssertEqual(route.steps[0].label(from: start), "Contains task")
        XCTAssertEqual(try DaymarkLink(url: XCTUnwrap(URL(string: start.address))), .record(.project, key))
        XCTAssertNil(full.route(from: start, to: goal, hops: 1))
        XCTAssertNil(full.route(from: start, to: goal, using: [.note, .project]))
        XCTAssertEqual(full.route(from: start, to: goal, using: [.task]), route)
        XCTAssertEqual(full.route(from: start, to: start)?.count, 0)
        let disabled = WorkspaceGraph(.init(projects: [project], notes: [note]))
        XCTAssertNil(disabled.route(from: start, to: goal))
        XCTAssertEqual(disabled.vertices.count, 2)
        XCTAssertEqual(disabled.count, 0)
        XCTAssertEqual(disabled.search(connected: true), [])
    }

    func testNoSharedTagEdgesOrAmbiguousReferencesAndNoLeakedBodies() throws {
        var first = Note(title: "Caption", body: "[[사진]]")
        first.tags = ["studio"]
        var second = Note(title: "사진", body: "PRIVATE")
        second.tags = first.tags
        let third = Note(title: second.title)
        let id = WorkReference(.note, first.id)
        let conflict = WorkspaceGraph(.init(notes: [first, second, third]))
        XCTAssertEqual(conflict.count, 0)
        let resolved = WorkspaceGraph(.init(notes: [first, second]))
        let found = try XCTUnwrap(resolved.neighbors(of: id).first)
        XCTAssertEqual(found.labels, ["Mentions"])
        XCTAssertEqual(found.edges.first?.relation, .reference)
        XCTAssertEqual(resolved.search("사진", kind: .note).map(\.id), [found.id])
        XCTAssertEqual(resolved.search("PRIVATE"), [])
        let encoded = try Database.encoder().encode(found.vertex)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains(second.body))
    }

    func testShortRoutesAreDeterministicAndIgnoreDuplicateConnections() throws {
        var first = Note(title: "A")
        var left = Note(title: "Left")
        var right = Note(title: "Right")
        var last = Note(title: "End")
        left.updatedAt = Date(timeIntervalSince1970: 1)
        right.updatedAt = left.updatedAt
        first.links = [left.id, right.id, left.id, first.id]
        left.links = [first.id, last.id]
        right.links = [last.id]
        last.links = [UUID()]
        let graph = WorkspaceGraph(.init(notes: [first, left, right, last]))
        let other = WorkspaceGraph(.init(notes: [right, first, last, left]))
        let a = WorkReference(.note, first.id), b = WorkReference(.note, last.id)
        XCTAssertEqual(graph.neighbors(of: a), other.neighbors(of: a))
        XCTAssertEqual(graph.neighbors(of: a).map(\.labels), [["Links to", "Linked from"], ["Links to"]])
        XCTAssertEqual(graph.degree(of: a), 2)
        XCTAssertEqual(graph.count, 5)
        XCTAssertEqual(graph.route(from: a, to: b)?.vertices.map(\.title), ["A", "Left", "End"])
        XCTAssertEqual(other.route(from: a, to: b), graph.route(from: a, to: b))
        XCTAssertNil(other.route(from: a, to: b, hops: 17))
    }

    func testTraceResearchAcrossRunsAndRoutines() throws {
        let task = WorkItem(title: "Print")
        let source = Note(title: "Price sheet")
        var research = ResearchQuestion(title: "Which paper?")
        research.sourceIDs = [source.id]
        let run = AgentRun(title: "Estimate cost", agent: "Estimator", provider: .external,
                           request: AgentRequest(prompt: "SECRET", taskID: task.id, noteIDs: [source.id]))
        let follow = AgentRun(title: "Confirm stock", agent: "Estimator", provider: .external,
                              request: AgentRequest(prompt: "SECRET-2", parentRunID: run.id))
        let job = Routine(title: "Daily prices", action: .feed, schedule: .daily(minute: 480))
        var attempt = RoutineRun(routineID: job.id, startedAt: Date(), scheduled: true)
        attempt.noteID = source.id
        let graph = WorkspaceGraph(.init(tasks: [task], notes: [source], questions: [research],
                                         agents: [run, follow], routines: [job], attempts: [attempt]))
        let start = WorkReference(.routine, job.id)
        let answer = try XCTUnwrap(graph.route(from: start, to: .init(.run, follow.id)))
        XCTAssertEqual(answer.steps.map(\.relation), [.digest, .includes, .followUp])
        XCTAssertEqual(graph.neighbors(of: .init(.question, research.id)).first?.labels, ["Reads from"])
        XCTAssertEqual(graph.neighbors(of: .init(.task, task.id)).first?.labels, ["Agent run"])
        XCTAssertEqual(graph.search("SECRET"), [])
    }
}
