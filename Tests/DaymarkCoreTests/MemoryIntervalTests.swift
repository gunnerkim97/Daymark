import XCTest
@testable import DaymarkCore

final class MemoryIntervalTests: XCTestCase {
    private func fixture(_ restriction: UUID? = nil) throws -> MemoryService {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("Dates.sqlite"))
        let memory = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.providers = [.projects, .library, .statements]
        policy.enabled = true
        policy.allowTools = true
        policy.embedding = .init(provider: .off)
        policy.toolProjectID = restriction
        try memory.configure(policy)
        return memory
    }
    private func at(_ value: Int) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + Double(value))
    }
    @discardableResult
    private func add(_ service: MemoryService, _ value: String, _ from: Int?, _ to: Int?,
                     predicate: String = "has owner", project: UUID? = nil, negated: Bool = false,
                     method: MemoryOrigin = .person, recorded: Int = 0) throws -> MemoryEntry {
        let entry = try MemoryEntry(subject: "Workshop", predicate: predicate, object: value, category: .decision,
                                    projectID: project, starts: from.map(at), ends: to.map(at), negated: negated,
                                    method: method, now: at(recorded))
        try service.database.save(entry)
        return entry
    }
    private func compare(_ s: MemoryService, until: Int = 100, include: Bool = false) throws -> MemoryIntervals {
        let anchor = try XCTUnwrap(s.timeline().first)
        return try s.compareDates(fact: anchor.id, from: at(0), until: at(until), includeSuggestions: include)
    }

    func testTouchingEndsDoNotConflictAndGapIsMeasuredOnce() throws {
        let s = try fixture()
        try add(s, "김", -10, 25)
        try add(s, "Lee", 25, 50)
        try add(s, "Choi", 60, 130)
        let dates = try compare(s)
        XCTAssertEqual(dates.spans.map(\.coverage), [.covered, .covered, .gap, .covered])
        XCTAssertEqual(dates.spans.map(\.seconds), [25, 25, 10, 40])
        XCTAssertEqual(dates.gapSeconds, 10)
        XCTAssertEqual(dates.conflictSeconds, 0)
        XCTAssertEqual(dates.span(at: at(25))?.members, [1])
        XCTAssertEqual(dates.span(at: at(50))?.members, [])
        XCTAssertNil(dates.span(at: at(100)))
        XCTAssertNil(dates.span(at: at(-1)))
        XCTAssertTrue(try s.receipts().isEmpty)
    }

    func testPartialAndTripleOverlapCountEachSecondOnce() throws {
        let s = try fixture()
        try add(s, "Kim", -10, 60)
        try add(s, "Lee", 10, 50)
        try add(s, "Choi", 20, 80)
        try add(s, "Other", 30, 45, negated: true)
        let dates = try compare(s)
        XCTAssertEqual(dates.conflictSeconds, 50)
        let span = try XCTUnwrap(dates.span(at: at(31)))
        XCTAssertEqual(span.disputed, Set([0, 1, 2]))
        XCTAssertEqual(span.members.count, 4)
        XCTAssertEqual(dates.gapSeconds, 20)
    }

    func testRepeatOfSameValueIsNotExclusiveConflict() throws {
        let s = try fixture()
        try add(s, "Mira", 10, 60)
        try add(s, "Mira", 50, 80)
        let dates = try compare(s)
        XCTAssertEqual(dates.duration(of: .overlap), 10)
        XCTAssertEqual(dates.conflictSeconds, 0)
    }

    func testOnlyActualDenialsDisputeMultiValuedPredicates() throws {
        let s = try fixture()
        try add(s, "Ink", -10, 70, predicate: "uses")
        try add(s, "Paper", 10, 80, predicate: "uses")
        try add(s, "Ink", 20, 90, predicate: "uses", negated: true)
        let dates = try compare(s)
        XCTAssertEqual(dates.span(at: at(20))?.disputed, Set([0, 2]))
        XCTAssertEqual(dates.conflictSeconds, 50)
        XCTAssertEqual(dates.duration(of: .overlap), 20)
    }

    func testRecordedDateLowerBoundIsVisibleAndOpenEndIsClipped() throws {
        let s = try fixture()
        try add(s, "New owner", nil, nil, recorded: 42)
        try add(s, "Past", -20, 0)
        try add(s, "Future", 100, nil)
        try add(s, "Empty", nil, 20, recorded: 25)
        let dates = try compare(s)
        XCTAssertEqual(dates.outsideRange, 2)
        XCTAssertEqual(dates.emptyRanges, 1)
        XCTAssertEqual(dates.rows.count, 1)
        XCTAssertEqual(dates.rows.first?.usesRecordDate, true)
        XCTAssertEqual(dates.gapSeconds, 42)
        XCTAssertEqual(dates.spans.last?.seconds, 58)
    }

    func testSuggestionsRequireOptInAndRejectionClearsConflict() throws {
        let s = try fixture()
        try add(s, "New owner", 0, nil)
        try add(s, "Guess", 50, nil, method: .worker)
        let initial = try compare(s)
        XCTAssertEqual(initial.omittedUnreviewed, 1)
        XCTAssertEqual(initial.conflictSeconds, 0)
        let proposed = try compare(s, include: true)
        XCTAssertNotEqual(initial.fingerprint, proposed.fingerprint)
        XCTAssertEqual(proposed.conflictSeconds, 50)
        let guess = try XCTUnwrap(proposed.rows.first(where: { $0.fact.object.name == "Guess" }))
        try s.review(guess.fact, as: .reject)
        let revised = try compare(s, include: true)
        XCTAssertEqual(revised.rejected, 1)
        XCTAssertEqual(revised.conflictSeconds, 0)
        XCTAssertNotEqual(revised.fingerprint, proposed.fingerprint)
    }

    func testDateComparisonStaysInExactProjectAndSubject() throws {
        let first = Project(name: "Project A"), second = Project(name: "Project B")
        let s = try fixture(first.id)
        try s.database.save(first)
        try s.database.save(second)
        try add(s, "Selected", 10, nil, project: first.id)
        try add(s, "Foreign", 10, nil, project: second.id)
        try add(s, "Unassigned", 10, nil)
        try add(s, "Other", 10, nil, predicate: "reports to", project: first.id)
        let facts = try s.timeline()
        let foreign = try XCTUnwrap(facts.first { $0.object.name == "Foreign" })
        let anchor = try XCTUnwrap(facts.first { $0.object.name == "Selected" })
        let free = try XCTUnwrap(facts.first { $0.object.name == "Unassigned" })
        let tools = MemoryService(database: s.database, access: .tools)
        let chosen = try tools.compareDates(fact: anchor.id, from: at(0), until: at(100))
        XCTAssertEqual(chosen.rows.map(\.id), [anchor.id])
        XCTAssertEqual(try s.compareDates(fact: free.id, from: at(0), until: at(100)).rows.map(\.id), [free.id])
        XCTAssertThrowsError(try tools.compareDates(fact: foreign.id, from: at(0), until: at(100)))
        XCTAssertThrowsError(try tools.compareDates(fact: free.id, from: at(0), until: at(100)))
        XCTAssertThrowsError(try tools.compareDates(fact: anchor.id, project: second.id, from: at(0), until: at(100)))
        var settings = try MemoryPolicy.current(s.database)
        settings.allowTools = false
        try s.configure(settings)
        XCTAssertThrowsError(try tools.compareDates(fact: anchor.id, from: at(0), until: at(100)))
    }

    func testDeletedClaimsDoNotAppearInPriorDateComparison() throws {
        let s = try fixture()
        try add(s, "Confirmed", 0, 50)
        let retired = try add(s, "Withdrawn", 40, 100)
        let old = try compare(s)
        let second = try Database(url: s.database.url)
        try second.delete(MemoryEntry.self, id: retired.id)
        let latest = try compare(s)
        XCTAssertNotEqual(old.fingerprint, latest.fingerprint)
        XCTAssertEqual(latest.gapSeconds, 50)
        XCTAssertEqual(latest.conflictSeconds, 0)
        XCTAssertThrowsError(try s.compareDates(fact: old.rows[1].id, from: at(0), until: at(100)))
    }

    func testInvalidRangeAndExcessiveGroupFailClosed() throws {
        let s = try fixture()
        try add(s, "Owner", 0, 50)
        let fact = try XCTUnwrap(s.timeline().first)
        XCTAssertThrowsError(try compare(s, until: 0))
        XCTAssertThrowsError(try compare(s, until: -10))
        XCTAssertThrowsError(try s.compareDates(fact: fact.id, from: at(0), until: at(0).addingTimeInterval(0.99)))
        XCTAssertThrowsError(try MemoryIntervals.build(anchor: fact,
            facts: Array(repeating: fact, count: MemoryIntervals.maximum + 1),
            from: at(0), until: at(100), includeSuggestions: true))
    }
}
