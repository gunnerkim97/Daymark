import XCTest
@testable import DaymarkCore

final class WorkerSummaryTests: XCTestCase {
    private func database() throws -> Database {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return try Database(url: folder.appendingPathComponent("status.sqlite"))
    }
    private func sample() throws -> (Database, AgentRun, AgentProfile) {
        let db = try database()
        let profile = AgentProfile(name: "Local account", provider: .omlx, model: "test")
        try db.save(profile)
        var run = AgentRun(title: "Private title", agent: "Private agent", provider: .external,
                           request: .init(prompt: "Private prompt", taskID: UUID(), noteIDs: [UUID()]))
        run.status = .running
        for index in 0..<24 {
            let previous = run
            run.summary = "진행 " + String(index)
            run.recordChange(from: previous)
        }
        run.output = "Private answer"
        try db.save(run)
        return (db, run, profile)
    }

    func testOptionalContentIsAbsentAndStatusHistoryIsBounded() throws {
        let (db, run, profile) = try sample()
        var options = WorkerSummary.Options(source: run.id, profile: profile.id)
        let basic = try WorkerSummary.preview(options, in: db)
        XCTAssertEqual(basic.updateCount, 8)
        XCTAssertFalse(basic.review.message.contains("Private"))
        XCTAssertFalse(basic.review.message.contains("진행 15"))
        XCTAssertTrue(basic.review.message.contains("진행 16"))
        XCTAssertTrue(basic.review.message.contains("진행 23"))
        XCTAssertFalse(basic.review.message.contains(run.id.uuidString))
        options.includeRequest = true
        options.includeResult = true
        let extra = try WorkerSummary.preview(options, in: db)
        XCTAssertTrue(extra.review.message.contains("Private prompt"))
        XCTAssertTrue(extra.review.message.contains("Private answer"))
        XCTAssertFalse(extra.review.message.contains("Private title"))
        XCTAssertThrowsError(try WorkerSummary.prepare(options, digest: basic.digest, in: db))
        XCTAssertEqual(try db.all(AgentRun.self).count, 1)
    }

    func testSummaryStaleProfileDoubleSubmitAndWorkerIdentity() throws {
        let (db, run, target) = try sample()
        let options = WorkerSummary.Options(source: run.id, profile: target.id)
        let initial = try WorkerSummary.preview(options, in: db)
        var profile = target
        profile.model = "other"
        try db.save(profile)
        XCTAssertThrowsError(try WorkerSummary.prepare(options, digest: initial.digest, in: db))
        let revised = try WorkerSummary.preview(options, in: db)
        let receipt = try WorkerSummary.prepare(options, digest: revised.digest, in: db)
        XCTAssertThrowsError(try WorkerSummary.prepare(options, digest: revised.digest, in: db))
        XCTAssertTrue(receipt.matches(run))
        var other = run
        other.id = UUID()
        XCTAssertFalse(receipt.matches(other))
        other.id = run.id
        other.summary = "Changed"
        XCTAssertFalse(receipt.matches(other))
        let report = try XCTUnwrap(db.get(AgentRun.self, id: receipt.agentRunID))
        XCTAssertNil(report.taskID)
        XCTAssertTrue(report.noteIDs.isEmpty)
        XCTAssertNil(report.parentRunID)
        XCTAssertEqual(WorkerStatus.list([run, report], summaries: [receipt]).count, 1)
        let reviewAttempt = WorkerSummary.Options(source: report.id, profile: profile.id)
        XCTAssertThrowsError(try WorkerSummary.preview(reviewAttempt, in: db))
    }
}
