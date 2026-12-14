import XCTest
import DaymarkCore

final class MemoryPathTests: XCTestCase {
    private func graph(_ notes: [Note], tasks: [WorkItem] = []) -> MemoryPathIndex {
        MemoryPathIndex(library: LibraryIndex(notes: notes), tasks: tasks)
    }

    func testAuthoredPathWinsOverSuggestionShortcutsAndPreservesDirection() throws {
        var first = Note(title: "First")
        var middle = Note(title: "지면", body: "Read [[Editorial]]")
        var third = Note(title: "Editorial")
        var end = Note(title: "End")
        first.links = [middle.id, first.id, UUID()]
        middle.links = [first.id]
        end.links = [third.id]
        first.tags = [" Planning "]
        end.tags = ["planning"]
        third.sourceURL = "https://example.org/notes"
        let index = graph([end, third, middle, first, first])
        let route = try index.route(from: first.id, to: end.id, includeSuggestions: true)
        XCTAssertEqual(route.status, .found)
        XCTAssertEqual(route.notes.map(\.id), [first.id, middle.id, third.id, end.id])
        XCTAssertEqual(route.notes.map(\.depth), [0, 1, 2, 3])
        XCTAssertEqual(route.notes[2].sourceURL, third.sourceURL)
        XCTAssertEqual(route.edges.map(\.kind), [.reciprocal, .reference, .backlink])
        XCTAssertEqual(route.edges.map(\.from), [first.id, middle.id, third.id])
        XCTAssertEqual(route.edges.map(\.to), [middle.id, third.id, end.id])
        XCTAssertEqual(route.suggestionCount, 0)
        let back = try index.route(from: end.id, to: first.id)
        XCTAssertEqual(back.edges.map(\.kind), [.link, .mentionedBy, .reciprocal])
        let short = try index.route(from: end.id, to: first.id, includeSuggestions: true, maxHops: 1)
        XCTAssertEqual(short.edges.map(\.kind), [.sharedTag])
        XCTAssertEqual(short.suggestionCount, 1)
        XCTAssertEqual(short.edges.first?.reason, "Shared tag #planning")
        XCTAssertEqual(try index.route(from: end.id, to: first.id, maxHops: 1).status, .hopLimit)
    }

    func testSuggestionsNeedExplicitConsentAndExistingTasks() throws {
        let work = WorkItem(title: "Check Korean copy")
        var a = Note(title: "Page 1")
        var b = Note(title: "지면 2")
        var c = Note(title: "Page 3")
        a.taskID = work.id
        b.taskID = work.id
        b.tags = ["검토", "검토", " "]
        c.tags = ["검토"]
        let missing = graph([a, b, c])
        XCTAssertEqual(try missing.route(from: a.id, to: c.id, includeSuggestions: true).status, .disconnected)
        let index = graph([a, b, c], tasks: [work])
        let authored = try index.route(from: a.id, to: c.id)
        XCTAssertEqual(authored.status, .disconnected)
        XCTAssertNil(authored.hops)
        XCTAssertTrue(authored.notes.isEmpty)
        XCTAssertTrue(authored.edges.isEmpty)
        let route = try index.route(from: a.id, to: c.id, includeSuggestions: true)
        XCTAssertEqual(route.notes.map(\.id), [a.id, b.id, c.id])
        XCTAssertEqual(route.edges.map(\.kind), [.sharedTask, .sharedTag])
        XCTAssertEqual(route.edges.map(\.isSuggestion), [true, true])
        XCTAssertTrue(route.edges[0].reason.contains(work.title))
        XCTAssertEqual(route.edges[0].sharedTaskID, work.id)
        XCTAssertNil(route.edges[0].sharedTag)
        XCTAssertEqual(route.edges[1].sharedTag, "검토")
        XCTAssertNil(route.edges[1].sharedTaskID)
        XCTAssertEqual(route.edges[1].reason, "Shared tag #검토")
        XCTAssertEqual(index.suggestions(around: a.id).map(\.id), [b.id])
        XCTAssertTrue(missing.suggestions(around: a.id).isEmpty)
        XCTAssertEqual(index.suggestions(around: b.id).map(\.kind), [.sharedTask, .sharedTag])
        let cluster = try index.cluster(around: a.id)
        XCTAssertEqual(cluster.notes.map(\.id), [a.id])
        XCTAssertTrue(cluster.edges.isEmpty)
        XCTAssertFalse(cluster.hasMore)
        XCTAssertEqual(index.library.note(a.id)?.links, [])
    }

    func testCyclesAndAmbiguousTitlesNeverInventRelationships() throws {
        var a = Note(title: "A", body: "[[Checklist]]")
        var b = Note(title: "B")
        var c = Note(title: "C")
        let ghost = Note(title: "Checklist"), duplicate = Note(title: "CHECKLIST")
        a.links = [b.id]
        b.links = [c.id]
        c.links = [a.id]
        let index = graph([a, b, c, ghost, duplicate])
        XCTAssertEqual(try index.route(from: a.id, to: ghost.id).status, .disconnected)
        XCTAssertEqual(try index.route(from: c.id, to: c.id).hops, 0)
        let all = try index.cluster(around: a.id, maxHops: 1)
        XCTAssertEqual(all.edges.map(\.kind), [.link, .backlink])
        XCTAssertEqual(all.notes.count, 3)
        XCTAssertFalse(all.hasMore)
        let small = try index.cluster(around: a.id, limit: 2)
        XCTAssertTrue(small.hasMore)
        XCTAssertEqual(small.notes.map(\.id), [a.id, b.id])
        XCTAssertEqual(small.edges.count, 1)
    }

    func testDepthBudgetAndDiscoveryOrderStayStable() throws {
        var a = Note(title: "Start")
        var b = Note(title: "Earlier")
        var c = Note(title: "Recent")
        var end = Note(title: "End")
        let more = Note(title: "Another hop")
        a.links = [b.id, c.id]
        b.links = [end.id]
        c.links = [end.id]
        end.links = [more.id]
        b.updatedAt = .distantPast
        c.updatedAt = .distantFuture
        let index = graph([a, b, c, end, more])
        let route = try index.route(from: a.id, to: end.id)
        XCTAssertEqual(route.notes.map(\.id), [a.id, c.id, end.id])
        let limited = try index.cluster(around: a.id, maxHops: 2)
        XCTAssertTrue(limited.hasMore)
        XCTAssertEqual(limited.notes.map(\.id), [a.id, c.id, b.id, end.id])
        XCTAssertEqual(limited.edges.last?.from, c.id)
        let exact = try index.cluster(around: a.id, maxHops: 3, limit: 5)
        XCTAssertFalse(exact.hasMore)
        XCTAssertEqual(exact.notes.last?.id, more.id)
        XCTAssertThrowsError(try index.route(from: UUID(), to: b.id))
        XCTAssertThrowsError(try index.route(from: a.id, to: UUID()))
        XCTAssertThrowsError(try index.route(from: a.id, to: b.id, maxHops: 13))
        XCTAssertThrowsError(try index.cluster(around: a.id, maxHops: 0))
        XCTAssertThrowsError(try index.cluster(around: a.id, limit: 129))
        XCTAssertThrowsError(try index.cluster(around: a.id, limit: 0))
    }

    func testExcerptsAreBoundedAndSourceCredentialsAreOmitted() throws {
        var note = Note(title: String(repeating: "지", count: 400), body: String(repeating: "🧭", count: 4000))
        note.origin = String(repeating: "o", count: 500)
        note.sourceURL = "https://u:p@example.org/private"
        let index = graph([note])
        let result = try index.route(from: note.id, to: note.id)
        let node = try XCTUnwrap(result.notes.first)
        XCTAssertEqual(node.title.count, 180)
        XCTAssertEqual(node.excerpt.count, 180)
        XCTAssertEqual(node.origin.count, 80)
        XCTAssertNil(node.sourceURL)
        XCTAssertEqual(try JSONDecoder().decode(MemoryPathResult.self, from: JSONEncoder().encode(result)), result)
    }

    func testCrowdedTagSearchReturnsHonestCutoff() throws {
        var notes = (0..<4100).map { Note(title: String($0)) }
        for i in notes.indices {
            notes[i].tags = ["busy"]
            notes[i].updatedAt = Date(timeIntervalSince1970: Double(i))
        }
        let isolated = Note(title: "Disconnected")
        let index = graph(notes + [isolated])
        XCTAssertEqual(try index.route(from: notes[4099].id, to: notes[0].id, includeSuggestions: true).hops, 1)
        let result = try index.route(from: notes[4099].id, to: isolated.id, includeSuggestions: true)
        XCTAssertEqual(result.status, .searchLimit)
        XCTAssertTrue(result.notes.isEmpty)
        XCTAssertNil(result.hops)
        XCTAssertEqual(try index.route(from: notes[4099].id, to: notes[4098].id, includeSuggestions: true).hops, 1)
    }
}
