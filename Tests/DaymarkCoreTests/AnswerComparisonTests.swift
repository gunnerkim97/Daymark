import XCTest
@testable import DaymarkCore

private struct ComparisonSecrets: AgentSecrets {
    func read(_ profile: AgentProfile) throws -> String? { nil }
    func set(_ key: String?, for profile: AgentProfile) throws {}
}

private actor ComparisonTransport: AgentTransporting {
    var messages = [String]()
    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        messages.append(message)
        return AgentResponse(text: "Start with the shortlist [A].", usage: .init(inputTokens: 30, outputTokens: 9))
    }
}

final class AnswerComparisonTests: XCTestCase {
    private typealias Compare = AnswerComparison
    private func sample() throws -> (Database, AgentProfile, AgentRun, AgentRun) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let db = try Database(url: directory.appendingPathComponent("comparison.sqlite"))
        let profile = AgentProfile(name: "Fixture", provider: .omlx, model: "fixture")
        var a = AgentRun(title: "Private title", agent: "Private reviewer", provider: .external,
                         request: .init(prompt: "Private prompt", taskID: UUID(), noteIDs: [UUID()]))
        a.output = "비밀🧑🏽‍🎨Shortlist\nPrivate appendix"
        a.status = .completed
        a.usage = AgentUsage(inputTokens: 0, outputTokens: 0, estimatedCostUSD: 0)
        var b = a
        b.id = UUID()
        b.output = "Check timing"
        b.usage = AgentUsage(inputTokens: 5)
        try db.save(profile)
        try db.save(a)
        try db.save(b)
        return (db, profile, a, b)
    }

    func testScopeRequiresOneCommonTaskOrOneCommonBatchAcrossEverySource() throws {
        let (_, _, first, second) = try sample()
        var a = first, b = second, c = second
        c.id = UUID()
        c.taskID = UUID()
        b.teamBatchID = UUID()
        c.teamBatchID = b.teamBatchID
        XCTAssertThrowsError(try Compare.compare([a, b, c]))
        XCTAssertThrowsError(try Compare.compare([b, b]))
        XCTAssertThrowsError(try Compare.compare([b]))
        a.taskID = nil
        b.taskID = nil
        XCTAssertThrowsError(try Compare.compare([a, b]))
        a.teamBatchID = b.teamBatchID
        XCTAssertEqual(try Compare.compare([c, a, b]).references.map(\.label), ["A", "B", "C"])
        var d = c, e = c
        d.id = UUID()
        e.id = UUID()
        XCTAssertEqual(try Compare.compare([c, a, b, d]).answers.count, 4)
        XCTAssertThrowsError(try Compare.compare([a, b, c, d, e]))
        for status in [AgentStatus.failed, .cancelled, .blocked, .running, .queued] {
            c.status = status
            XCTAssertThrowsError(try Compare.compare([b, c]))
        }
        c.status = .completed
        c.output = " \n "
        XCTAssertThrowsError(try Compare.compare([b, c]))
    }

    func testOnlySelectedUnicodeTextLeavesTheReportAndZeroUsageDiffersFromUnknown() throws {
        let (db, profile, a, b) = try sample()
        let report = try Compare.inspect([.init(a.id, start: 3, count: 9), .init(b.id)], in: db)
        XCTAssertEqual(report.answers.map(\.text), ["Shortlist", "Check timing"])
        XCTAssertEqual(report.usage.metered, 1)
        XCTAssertEqual(report.usage.priced, 1)
        XCTAssertEqual(report.usage.totalTokens, 0)
        let preview = try Compare.preview(report, profile: profile.id, goal: .actions, focus: "Review options", in: db)
        for included in ["Shortlist", "Check timing", "Review options", "[A]", "[B]"] {
            XCTAssertTrue(preview.message.contains(included))
        }
        for excluded in ["Private", "비밀", a.id.uuidString, a.taskID?.uuidString ?? ""] {
            XCTAssertFalse(preview.message.contains(excluded))
        }
        let altered = try Compare.preview(report, profile: profile.id, goal: .decision, in: db)
        XCTAssertThrowsError(try Compare.prepare(altered, digest: preview.digest, in: db))
        XCTAssertThrowsError(try Compare.preview(report, profile: profile.id, focus: String(repeating: "a", count: 601), in: db))
        XCTAssertEqual(try db.all(AgentRun.self).count, 2)
    }

    func testMatchingIsLiteralCaseInsensitiveAndBoundedToEachSelectedPassage() throws {
        let (_, _, first, b) = try sample()
        var a = first
        a.output = "비밀 🧑🏽‍🎨 (A) (a) (A)"
        let report = try Compare.compare([a, b], passages: [a.id: .init(a.id, start: 3, count: 9)])
        let passage = report.answers[0]
        XCTAssertEqual(passage.matches(" (a) ").map { String(passage.text[$0]) }, ["(A)", "(a)"])
        XCTAssertEqual(passage.matches("🧑🏽‍🎨").count, 1)
        XCTAssertTrue(passage.matches("비밀").isEmpty)
        XCTAssertTrue(passage.matches("  ").isEmpty)
        XCTAssertTrue(passage.matches(".*").isEmpty)
        XCTAssertTrue(report.answers[1].matches("(a)").isEmpty)
    }

    func testDefaultExcerptAndMalformedPassages() throws {
        let (db, _, first, b) = try sample()
        var a = first
        a.output = String(repeating: "🧑🏽‍🎨", count: 2_501)
        try db.save(a)
        let report = try Compare.inspect([.init(a.id), .init(b.id)], in: db)
        XCTAssertTrue(report.answers[0].isExcerpt)
        XCTAssertEqual(report.answers[0].text.count, 2_500)
        for (start, count) in [(-1, 2), (2_501, 1), (Int.max, 1), (1, Int.max), (1, 0), (0, 2_501), (2_500, 2)] {
            XCTAssertThrowsError(try Compare.inspect([.init(a.id, start: start, count: count), .init(b.id)], in: db))
        }
    }

    func testStaleAnswerOutsideSelectionAndEditedDestinationPreventQueueing() throws {
        let (db, target, first, b) = try sample()
        let report = try Compare.inspect([.init(first.id, start: 3, count: 9), .init(b.id)], in: db)
        let reviewed = try Compare.preview(report, profile: target.id, in: db)
        var a = first
        a.output += " updated"
        try db.save(a)
        XCTAssertFalse(report.references[0].matches(a))
        XCTAssertThrowsError(try Compare.preview(report, profile: target.id, in: db))
        XCTAssertThrowsError(try Compare.prepare(reviewed, digest: reviewed.digest, in: db))
        try db.save(first)
        var profile = target
        profile.endpoint = "http://127.0.0.1:8181/v1"
        try db.save(profile)
        XCTAssertThrowsError(try Compare.prepare(reviewed, digest: reviewed.digest, in: db))
        XCTAssertEqual(try db.all(AgentRun.self).count, 2)
    }

    func testSourceRemovalBeforeExecutionAndRetryWithMetering() async throws {
        let (db, profile, a, b) = try sample()
        let transport = ComparisonTransport()
        let service = AgentService(database: db, secrets: ComparisonSecrets(), transport: transport)
        let selected = try Compare.compare([a, b])
        let preview = try Compare.preview(selected, profile: profile.id, in: db)
        let queued = try Compare.prepare(preview, digest: preview.digest, in: db)
        XCTAssertThrowsError(try Compare.prepare(preview, digest: preview.digest, in: db))
        try db.delete(AgentRun.self, id: a.id)
        let failed = try await service.execute(queued.id)
        XCTAssertEqual(failed.status, .failed)
        let before = await transport.messages
        XCTAssertTrue(before.isEmpty)
        try db.save(a)
        let retry = try Compare.prepare(preview, digest: preview.digest, in: db)
        let completed = try await service.execute(retry.id)
        XCTAssertEqual(completed.status, .completed)
        XCTAssertNil(completed.taskID)
        XCTAssertNil(completed.teamBatchID)
        XCTAssertNil(completed.parentRunID)
        XCTAssertTrue(completed.noteIDs.isEmpty)
        let after = await transport.messages
        XCTAssertEqual(after, [preview.message])
        XCTAssertEqual(completed.usage.totalTokens, 39)
        XCTAssertEqual(completed.comparison?.references, selected.references)
        XCTAssertThrowsError(try Compare.prepare(preview, digest: preview.digest, in: db))
        let workers = try WorkerStatus.list(db.all(AgentRun.self), summaries: [])
        XCTAssertEqual(Set(workers.map(\.id)), Set([a.id, b.id]))
        XCTAssertThrowsError(try WorkerSummary.preview(.init(source: completed.id, profile: profile.id), in: db))
        try db.delete(AgentRun.self, id: b.id)
        let saved = try XCTUnwrap(db.get(AgentRun.self, id: completed.id))
        XCTAssertTrue(saved.prompt.contains(b.output))
        XCTAssertEqual(saved.comparison?.passages(in: saved.prompt), ["A": a.output, "B": b.output])
        XCTAssertNil(saved.comparison?.passages(in: saved.prompt + "edited"))
        XCTAssertEqual(saved.comparison?.references.last?.runID, b.id)
    }
}
