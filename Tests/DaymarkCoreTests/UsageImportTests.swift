import XCTest
@testable import DaymarkCore

final class UsageImportTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func file(_ text: String, ext: String = "jsonl") throws -> URL {
        let url = try directory().appendingPathComponent("Private-저장소.\(ext)")
        try Data(text.utf8).write(to: url)
        return url
    }

    private func codex(_ input: Int, _ output: Int, time: String = "2026-05-01T12:30:11Z") -> String {
        """
        {"type":"event_msg","timestamp":"\(time)","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\(input),"output_tokens":\(output),"cached_input_tokens":3,"reasoning_output_tokens":2,"total_tokens":\(input+output)},"last_token_usage":{"input_tokens":10000}}}}
        """
    }

    private let meta = #"{"type":"session_meta","payload":{"id":"0dcf5ea4-4c18-4476-bd6b-5a6400a0b094","cwd":"PrivatePath"}}"#

    private func claude(_ request: String, _ output: Int, session: String = "rawSession") -> String {
        """
        {"type":"assistant","timestamp":"2026-05-02T05:00:00.123+09:00","sessionId":"\(session)","requestId":"\(request)","message":{"id":"\(request)_msg","model":"claude-sonnet-4-6","content":"PrivateOutput","usage":{"input_tokens":10,"cache_creation_input_tokens":20,"cache_read_input_tokens":30,"output_tokens":\(output)}}}
        """
    }

    private func gemini(_ id: String, _ model: String, total: Int = 107) -> String {
        """
        {"type":"gemini","id":"\(id)","timestamp":"2026-05-02T03:00:00.000Z","model":"\(model)","tokens":{"input":80,"cached":40,"output":20,"thoughts":5,"tool":2,"total":\(total)}}
        """
    }

    func testSeparateScopeUTCDaysCacheArithmeticAndRedaction() throws {
        let db = try Database(url: directory().appendingPathComponent("test.sqlite"))
        let code = try file([meta, codex(80, 4), codex(80, 4), codex(95, 8, time: "2026-05-01T19:00:00-07:00")].joined(separator: "\r\n"))
        let notice = #"{"type":"assistant","message":{"usage":{"input_tokens":0,"output_tokens":0}}}"#
        let claudeFile = try file([notice, claude("reqPrivate", 5), claude("reqPrivate", 15), claude("reqPrivate", 7)].joined(separator: "\n"))
        let gem = try file("""
        {"sessionId":"hiddenSession","projectHash":"privateHash","directories":["/private"]}

        {"id":"plain","type":"user","content":"PrivatePrompt"}
        \(gemini("rawMessage", "gemini-4-neon"))
        {"$set":{"messages":[\(gemini("rawMessage", "gemini-4-neon")), \(gemini("rawMessage2", "gemini-4-carbon"))]}}
        \(gemini("rawMessage3", "PrivateModel"))
        """)
        let plan = try UsageImportPlan(files: [code, claudeFile, gem], existing: [])
        XCTAssertEqual(try db.all(UsageImportRecord.self), [])
        XCTAssertEqual(plan.changes, [.codex: 103, .claude: 75, .geminiCLI: 321])
        XCTAssertEqual(plan.added, 3)
        let undo = try plan.apply(to: db)
        let records = try Database(url: db.url).all(UsageImportRecord.self)
        XCTAssertEqual(try db.all(AgentRun.self), [])
        let report = UsageImportSummary(records)
        XCTAssertEqual(report.input, 95 + 60 + 82 * 3)
        XCTAssertEqual(report.output, 8 + 15 + 25 * 3)
        XCTAssertEqual(report.byDay, ["2026-05-01": 159, "2026-05-02": 340])
        XCTAssertEqual(report.days, ["2026-05-02", "2026-05-01"])
        XCTAssertEqual(report.byFamily, [.codex: 103, .sonnet: 75, .neon: 107, .carbon: 107, .otherGemini: 107])
        XCTAssertEqual(UsageImportSummary(records, provider: .codex, day: "2026-05-02").total, 19)
        let now = try Date.ISO8601FormatStyle().parse("2026-05-08T08:00:00Z")
        XCTAssertEqual(UsageImportSummary(records, lastDays: 7, now: now).total, 340)
        let json = String(decoding: try Database.encoder().encode(records), as: UTF8.self)
        for fragment in ["private", "저장소", "rawSession", "rawMessage", "hiddenSession", "05:00", "0dcf5ea4-4c18"] {
            XCTAssertFalse(json.localizedCaseInsensitiveContains(fragment))
        }
        try undo.apply(to: db)
        XCTAssertEqual(try db.all(UsageImportRecord.self), [])
    }

    func testGeminiLegacyJSONAndAppendOnlyVersionsShareIdentity() throws {
        let db = try Database(url: directory().appendingPathComponent("test.sqlite"))
        let item = gemini("message", "gemini-4-hydrogen")
        let legacy = try file("""
        {
            "sessionId":"session",
            "projectHash":"redacted",
            "messages":[\(item)]
        }
        """, ext: "json")
        let more = try file("""
        {"$set":{"sessionId":"session","projectHash":"redacted"}}
        \(item)
        \(gemini("more", "gemini-4-argon"))
        """)
        let first = try UsageImportPlan(files: [legacy, more, more], existing: [])
        XCTAssertEqual(first.added, 1)
        XCTAssertEqual(first.skipped, [.older: 1, .duplicate: 1])
        XCTAssertEqual(first.changes, [.geminiCLI: 214])
        _ = try first.apply(to: db)
        let records = try db.all(UsageImportRecord.self)
        let again = try UsageImportPlan(files: [more, legacy], existing: records)
        XCTAssertEqual(again.skipped, [.older: 1, .duplicate: 1])
        XCTAssertFalse(again.canApply)
        XCTAssertThrowsError(try again.apply(to: db))
        XCTAssertEqual(UsageImportSummary(records).byFamily, [.hydrogen: 107, .argon: 107])
    }

    func testGrowingSessionsConflictsAndReversibleRemoval() throws {
        let db = try Database(url: directory().appendingPathComponent("test.sqlite"))
        let other = try Database(url: db.url)
        let short = try file(claude("req_a", 10))
        let longer = try file(claude("req_a", 18) + "\n" + claude("req_b", 2))
        let copied = try file(claude("req_a", 18, session: "branch"))
        let initial = try UsageImportPlan(files: [short], existing: [])
        let undo = try initial.apply(to: db)
        let saved = try db.all(UsageImportRecord.self)
        let next = try UsageImportPlan(files: [longer, copied], existing: saved)
        XCTAssertEqual(next.skipped, [.overlap: 1])
        XCTAssertEqual(next.added, 0)
        XCTAssertEqual(next.updated, 1)
        XCTAssertEqual(next.changes, [.claude: 70])
        let restore = try next.apply(to: other)
        XCTAssertThrowsError(try next.apply(to: db))
        XCTAssertThrowsError(try undo.apply(to: db))
        XCTAssertThrowsError(try UsageImportPlan.clear(saved, in: db))
        XCTAssertEqual(UsageImportSummary(try db.all(UsageImportRecord.self)).total, 140)
        try restore.apply(to: db)
        XCTAssertEqual(try db.all(UsageImportRecord.self), saved)
        let undoClear = try UsageImportPlan.clear(saved, in: db)
        XCTAssertEqual(try db.all(UsageImportRecord.self), [])
        try undoClear.apply(to: other)
        XCTAssertEqual(try db.all(UsageImportRecord.self), saved)
    }

    func testInvalidCountsForksMixedFilesAndSizeGuards() throws {
        let bad = try file(meta + "\n" + codex(100, 9) + "\n" + codex(20, 2))
        let fork = try file(#"{"type":"session_meta","payload":{"id":"fork","forked_from_id":"parent"}}"#)
        let two = try file(claude("a", 20) + "\n" + claude("b", 10, session: "other"))
        let wrong = try file(#"{"sessionId":"id","projectHash":"hash"}"# + "\n" + gemini("a", "neon", total: 50))
        let noise = try file(#"{"type":"response_item","content":"example"}"#)
        let large = try file("x")
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 64 * 1024 * 1024 + 1)
        try handle.close()
        let link = try directory().appendingPathComponent("linked.jsonl")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: bad)
        let invalid = try ["true", "-1", "1.5", "1000000000001", "null", #""10""#].map {
            try file(claude("id", 3).replacingOccurrences(of: #""input_tokens":10"#, with: "\"input_tokens\":\($0)"))
        }
        let dates = try ["2026-02-31T14:00:00Z", "2026-04-12T12:00:00Zjunk"].map {
            try file(meta + "\n" + codex(8, 2, time: $0))
        }
        let files = try [bad, fork, two, wrong, noise, large, link, file(meta), file("broken")] + invalid + dates
        let plan = try UsageImportPlan(files: files, existing: [])
        XCTAssertFalse(plan.canApply)
        XCTAssertEqual(plan.skipped, [.fork: 1, .invalid: 12, .unsupported: 1, .tooLarge: 1, .unavailable: 1, .noUsage: 1])
        XCTAssertThrowsError(try UsageImportPlan(files: Array(repeating: bad, count: 51), existing: []))
    }
}
