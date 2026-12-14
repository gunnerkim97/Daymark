import XCTest
@testable import DaymarkCore

final class MemoryIndexProgressTests: XCTestCase {
    private final class Log: @unchecked Sendable {
        private var values = [MemoryIndexProgress]()
        private let lock = NSLock()
        var rows: [MemoryIndexProgress] { lock.withLock { values } }
        func record(_ item: MemoryIndexProgress) { lock.withLock { values.append(item) } }
    }

    private func workspace() throws -> MemoryService {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Progress.sqlite"))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.allowTools = true
        policy.providers = [.library]
        policy.embedding = .init(provider: .off)
        let service = MemoryService(database: db)
        try service.configure(policy)
        return service
    }

    func testIndexObserverReportsActualWorkAndNoText() throws {
        let s = try workspace()
        var notes = (1...23).map { Note(title: "Work \($0)", body: "Ink \($0) uses Blue.") }
        for note in notes { try s.database.save(note) }
        let log = Log()
        let report = try s.synchronize { log.record($0) }
        let rows = log.rows
        XCTAssertTrue(report.rebuilt)
        XCTAssertEqual(rows.first?.phase, .checking)
        XCTAssertEqual(rows.last?.phase, .verifying)
        XCTAssertEqual(rows.map(\.sequence), Array(1...rows.count))
        XCTAssertTrue(rows.allSatisfy { $0.attempt == 1 && $0.elapsed >= 0 })
        for (phase, expected) in [(MemoryIndexProgress.Phase.records, report.changedSources),
                                  (.relationships, report.changedFacts)] {
            let checks = rows.filter { $0.phase == phase }
            XCTAssertEqual(checks.first?.processed, 0)
            XCTAssertEqual(checks.last?.processed, expected)
            XCTAssertEqual(checks.last?.total, expected)
            XCTAssertTrue(expected > 0)
        }
        XCTAssertTrue(rows.contains { $0.phase == .compacting })
        XCTAssertFalse(String(describing: rows).contains("Blue"))
        let noChange = Log()
        _ = try s.synchronize { noChange.record($0) }
        XCTAssertEqual(noChange.rows.map(\.phase), [.checking, .verifying])
        notes[0].body = "Ink 1 uses Green."
        try s.database.save(notes[0])
        let small = Log()
        _ = try s.synchronize { small.record($0) }
        XCTAssertEqual(small.rows.last { $0.phase == .records }?.total, 1)
        let remote = MemoryService(database: s.database, access: .tools)
        let forbidden = Log()
        XCTAssertThrowsError(try remote.synchronize { forbidden.record($0) })
        XCTAssertTrue(forbidden.rows.isEmpty)
    }

    func testRateLimitsPreservePhaseEdgesAndStartAgainOnRetry() throws {
        let log = Log()
        var time = 30.0
        let counter = MemoryIndexReporter({ log.record($0) }, clock: { time })
        counter.begin()
        for i in 0...1024 {
            if i == 300 || i == 700 { time += 0.6 }
            counter.send(.records, completed: i, total: 1024)
        }
        counter.begin()
        counter.send(.verifying)
        XCTAssertEqual(log.rows.map(\.processed), [0, 0, 320, 704, 1024, 0, 0])
        XCTAssertEqual(log.rows.map(\.attempt), [1, 1, 1, 1, 1, 2, 2])
        XCTAssertEqual(log.rows.map(\.sequence), Array(1...7))
    }
}
