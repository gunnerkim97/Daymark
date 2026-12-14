import XCTest
import CryptoKit
@testable import DaymarkCore

private struct DiaryNoSecrets: AgentSecrets {
    func read(_ profile: AgentProfile) throws -> String? { throw DaymarkError("Unexpected key lookup") }
    func set(_ key: String?, for profile: AgentProfile) throws { throw DaymarkError("Unexpected key save") }
}

private actor DiaryTransport: AgentTransporting {
    var messages = [String]()
    var failing = false
    func fail() { failing = true }
    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        messages.append(message)
        progress("PRIVATE_STREAMED_LINE")
        if failing { throw DaymarkError("PRIVATE_ERROR \(message)") }
        return AgentResponse(text: "[1] PRIVATE_SUGGESTION", model: "PRIVATE_PROVIDER_METADATA",
                             usage: AgentUsage(inputTokens: 82, outputTokens: 30))
    }
}

final class DiaryCompanionTests: XCTestCase {
    private let day = DiaryDay.date("2026-12-14")!
    private func database() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("writing.sqlite"))
    }

    private func makeSubmission(_ service: AgentService, endpoint: String? = nil) throws -> DiarySubmission {
        let profile = try service.saveProfile(AgentProfile(name: "Studio", provider: .llamaCpp,
                                                          model: "writer", endpoint: endpoint))
        var task = WorkItem(title: "PRIVATE_TITLE")
        task.day = day
        task.minute = 330
        task.notes = "Do not share this task note"
        task.steps = [.init(title: "Do not share steps")]
        task.tags = ["SECRET_TAG"]
        try service.database.save(task)
        var memory = DiaryEntry(day: try XCTUnwrap(DiaryDay.date("2026-12-07")))
        memory.text = "PRIVATE_EARLIER_ENTRY"
        let prior = try DiaryDraft(memory).commit(in: service.database)
        var entry = DiaryEntry(day: day)
        entry.text = "UNSELECTED_IN_PROGRESS"
        _ = try DiaryDraft(entry).checkpoint(in: service.database)
        let sources = try [XCTUnwrap(DiaryMoment(task: task)), XCTUnwrap(DiaryMoment(entry: prior))]
        return try DiarySubmission(dayKey: entry.dayKey, profile: profile, sources: sources, style: .compare, language: .korean)
    }

    func testSelectionAndLanguage() throws {
        let service = AgentService(database: try database(), secrets: DiaryNoSecrets(), transport: DiaryTransport())
        let value = try makeSubmission(service)
        XCTAssertTrue(value.message.contains("Write in Korean"))
        XCTAssertTrue(value.message.contains("PRIVATE_TITLE"))
        XCTAssertTrue(value.message.contains("PRIVATE_EARLIER_ENTRY"))
        XCTAssertTrue(value.message.contains("Planned"))
        for word in ["SECRET_TAG", "Do not share", "UNSELECTED", value.profile.id.uuidString,
                     value.sources[0].link.sourceID.uuidString, value.sources[1].link.fingerprint] {
            XCTAssertFalse(value.message.contains(word))
        }
        let first = value.sources[0]
        XCTAssertThrowsError(try DiarySubmission(dayKey: value.dayKey, profile: value.profile, sources: []))
        XCTAssertThrowsError(try DiarySubmission(dayKey: value.dayKey, profile: value.profile, sources: [first, first]))
        XCTAssertThrowsError(try DiarySubmission(dayKey: value.dayKey, profile: value.profile, sources: [first], style: .compare))
        XCTAssertThrowsError(try DiarySubmission(dayKey: "2026-12-07", profile: value.profile, sources: [value.sources[1]]))
        let single = try DiarySubmission(dayKey: value.dayKey, profile: value.profile, sources: [first])
        XCTAssertFalse(single.message.contains("PRIVATE_EARLIER_ENTRY"))
        var change = value.profile
        change.model = "other"
        try service.saveProfile(change)
        XCTAssertThrowsError(try service.prepareDiary(value))
        XCTAssertTrue(try service.database.all(AgentRun.self).isEmpty)
    }

    func testOnlyMetadataIsStoredAndNoReplay() async throws {
        let db = try database()
        let transport = DiaryTransport()
        let service = AgentService(database: db, secrets: DiaryNoSecrets(), transport: transport)
        let submission = try makeSubmission(service)
        let ticket = try service.prepareDiary(submission)
        do { _ = try await service.execute(ticket.id); XCTFail("Ordinary replay") } catch {}
        let words = try await service.executeDiary(ticket)
        XCTAssertEqual(words, "[1] PRIVATE_SUGGESTION")
        let finished = try XCTUnwrap(db.get(AgentRun.self, id: ticket.id))
        XCTAssertEqual(finished.status, .completed)
        XCTAssertEqual(finished.diaryAssist, true)
        XCTAssertEqual(finished.usage.inputTokens, 82)
        XCTAssertEqual(finished.usage.outputTokens, 30)
        XCTAssertTrue(finished.prompt.isEmpty && finished.output.isEmpty)
        XCTAssertFalse(String(decoding: try Database.encoder().encode(finished), as: UTF8.self).contains("PRIVATE"))
        do { _ = try await service.executeDiary(ticket); XCTFail("Duplicate execution") } catch {}
        let messages = await transport.messages
        XCTAssertEqual(messages, [submission.message])
    }

    func testStaleSelectionAndCancellationDoNotReachTransport() async throws {
        let db = try database()
        let transport = DiaryTransport()
        let service = AgentService(database: db, secrets: DiaryNoSecrets(), transport: transport)
        let submission = try makeSubmission(service)
        let cancelled = try service.prepareDiary(submission)
        _ = try service.cancel(cancelled.id)
        do { _ = try await service.executeDiary(cancelled); XCTFail("Sent after cancel") } catch {}
        let ticket = try service.prepareDiary(submission)
        var task = try XCTUnwrap(db.get(WorkItem.self, id: submission.sources[0].link.sourceID))
        task.completedAt = day
        try db.save(task)
        XCTAssertThrowsError(try service.prepareDiary(submission))
        do { _ = try await service.executeDiary(ticket); XCTFail("Sent old plan") } catch {}
        XCTAssertEqual(try db.get(AgentRun.self, id: ticket.id)?.status, .failed)
        let messages = await transport.messages
        XCTAssertTrue(messages.isEmpty)
    }

    func testProviderErrorsDoNotEchoPrivateMaterial() async throws {
        let db = try database()
        let transport = DiaryTransport()
        await transport.fail()
        let service = AgentService(database: db, secrets: DiaryNoSecrets(), transport: transport)
        let submission = try makeSubmission(service)
        let ticket = try service.prepareDiary(submission)
        do { _ = try await service.executeDiary(ticket); XCTFail("Expected failure") }
        catch { XCTAssertFalse(error.localizedDescription.contains("PRIVATE")) }
        let failed = try XCTUnwrap(db.get(AgentRun.self, id: ticket.id))
        XCTAssertEqual(failed.status, .failed)
        XCTAssertFalse(String(decoding: try Database.encoder().encode(failed), as: UTF8.self).contains("PRIVATE"))
    }

    func testReplyReferencesAreCheckedBeforeAttribution() throws {
        let lines = DiarySuggestion.read("[2] [1] 어떤 게 바뀌었을까?\n[3] Unseen\n[1][1] Duplicate\nNo source\n[0] Invalid", sourceCount: 2)
        XCTAssertEqual(lines.count, 5)
        XCTAssertEqual(lines[0].words, "어떤 게 바뀌었을까?")
        XCTAssertEqual(lines[0].references, [2, 1])
        XCTAssertFalse(lines[0].warning)
        XCTAssertTrue(lines.dropFirst().allSatisfy { $0.warning && $0.references.isEmpty })
        XCTAssertLessThanOrEqual(DiarySuggestion.read(String(repeating: "word\n", count: 9999), sourceCount: 1).count, 8)
    }

    /// A single ephemeral loopback server accepts only synthetic review
    /// material. This exercises URLSession and the real response parser.
    func testLoopbackUsesExactlyTheReviewedMessage() async throws {
        let fixture = Process()
        let stdout = Pipe()
        fixture.standardOutput = stdout
        fixture.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        fixture.arguments = ["-I", "-B", "-u", "-c", #"""
import hashlib, http.server, json
class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass
    def do_POST(self):
        assert self.path == "/v1/chat/completions"
        assert "Authorization" not in self.headers
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        assert payload["model"] == "writer" and len(payload["messages"]) == 1
        article = payload["messages"][0]["content"]
        answer = "[1] " + hashlib.sha256(article.encode()).hexdigest()
        data = json.dumps(dict(choices=[dict(message=dict(content=answer))],
                         usage=dict(prompt_tokens=25, completion_tokens=9))).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
with http.server.HTTPServer(("127.0.0.1", 0), Handler) as server:
    server.timeout = 10
    print(server.server_port, flush=True)
    server.handle_request()
"""#]
        try fixture.run()
        defer { if fixture.isRunning { fixture.terminate() } }
        let bytes = stdout.fileHandleForReading.availableData
        let port = try XCTUnwrap(Int(String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        let service = AgentService(database: try database(), secrets: DiaryNoSecrets(), transport: AgentTransport())
        let submission = try makeSubmission(service, endpoint: "http://127.0.0.1:\(port)/v1")
        let ticket = try service.prepareDiary(submission)
        let result = try await service.executeDiary(ticket)
        let digest = SHA256.hash(data: Data(submission.message.utf8)).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(result, "[1] " + digest)
        XCTAssertEqual(try service.database.get(AgentRun.self, id: ticket.id)?.usage.inputTokens, 25)
    }
}
