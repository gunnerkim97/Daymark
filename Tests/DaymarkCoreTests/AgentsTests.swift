import XCTest
@testable import DaymarkCore

private final class FixtureSecrets: AgentSecrets, @unchecked Sendable {
    private let lock = NSLock()
    private var keys = [String: String]()
    func read(_ profile: AgentProfile) throws -> String? { lock.withLock { keys[profile.credentialScope] } }
    func set(_ key: String?, for profile: AgentProfile) throws { lock.withLock { keys[profile.credentialScope] = key } }
}

private actor FixtureTransport: AgentTransporting {
    var calls = 0
    var messages = [String]()
    var delay: Duration
    init(delay: Duration = .zero) { self.delay = delay }

    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        calls += 1
        messages.append(message)
        progress("Working on a draft")
        try await Task.sleep(for: delay)
        return AgentResponse(text: "Two next steps.\n- Create a shortlist\n1. Set a date\n* Create a shortlist",
                             model: "fixture", usage: AgentUsage(inputTokens: 30, outputTokens: 12, cachedInputTokens: 10))
    }
}

final class AgentsTests: XCTestCase {
    private func db() throws -> Database {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: temp) }
        return try Database(url: temp.appendingPathComponent("isolated.sqlite"))
    }

    func testActivityIsBoundedAndStaleUpdatesStayOutOfHistory() throws {
        let database = try db()
        let service = AgentService(database: database)
        let run = try service.beginExternal(title: "Check publication", agent: "Proofreader")
        for i in 1...49 {
            try service.report(id: run.id, status: .running, summary: "Checked page \(i)", sequence: i)
        }
        try service.report(id: run.id, status: .failed, summary: "Old event", sequence: 32)
        try service.report(id: run.id, status: .running, summary: "Checked page 49", sequence: 50)
        try service.report(id: run.id, status: .blocked, summary: "Confirm release date", sequence: 51)
        let current = try service.report(id: run.id, status: .completed, summary: "Ready for review", sequence: 52)
        let entries = try XCTUnwrap(current.activity)
        XCTAssertEqual(entries.count, AgentRun.activityLimit)
        XCTAssertEqual(entries.last?.summary, "Ready for review")
        XCTAssertEqual(entries.suffix(2).first?.status, .blocked)
        XCTAssertFalse(entries.contains { $0.summary == "Old event" })
        XCTAssertEqual(entries.filter { $0.summary == "Checked page 49" }.count, 1)
        let stored = try database.get(AgentRun.self, id: run.id)
        XCTAssertEqual(stored?.activity?.map(\.summary), entries.map(\.summary))
    }

    func testExplicitContextAndResponseHistory() async throws {
        let database = try db()
        let transport = FixtureTransport()
        let service = AgentService(database: database, secrets: FixtureSecrets(), transport: transport)
        var profile = AgentProfile(provider: .omlx, model: "test")
        profile.inputPrice = 2
        profile.outputPrice = 5
        profile.cachedPrice = 0.5
        try service.saveProfile(profile)
        var item = WorkItem(title: "Plan an exhibition")
        item.notes = "Red gallery"
        item.steps = [Step(title: "Collect dimensions")]
        try database.save(item)
        let note = Note(title: "Guest list", body: "One invited speaker")
        var excluded = Note(title: "Other speaker", body: "Private note")
        excluded.taskID = item.id
        try database.save(note)
        try database.save(excluded)
        let request = AgentRequest(prompt: "Make a plan", role: .planner, taskID: item.id, noteIDs: [note.id])
        let preview = try service.message(for: request)
        XCTAssertTrue(preview.contains("Red gallery"))
        XCTAssertTrue(preview.contains("Collect dimensions"))
        XCTAssertTrue(preview.contains("One invited speaker"))
        XCTAssertFalse(preview.contains("Private note"))
        let run = try await service.run(request)
        let messages = await transport.messages
        XCTAssertEqual(messages, [preview])
        XCTAssertEqual(run.status, .completed)
        XCTAssertEqual(run.summary, "Two next steps.")
        XCTAssertEqual(run.suggestedSteps, ["Create a shortlist", "Set a date"])
        XCTAssertEqual(run.usage.totalTokens, 42)
        XCTAssertEqual(try XCTUnwrap(run.usage.estimatedCostUSD), 0.000105, accuracy: 0.00000001)
        XCTAssertEqual(run.model, "fixture")
        XCTAssertEqual(try database.get(AgentRun.self, id: run.id)?.status, .completed)
        XCTAssertEqual(try database.get(WorkItem.self, id: item.id)?.steps.count, 1)
        XCTAssertEqual(try service.cancel(run.id).status, .completed)
        do { try await service.execute(run.id); XCTFail("Run claimed twice") } catch {}
        let calls = await transport.calls
        XCTAssertEqual(calls, 1)
    }

    func testChangedContextAndRemovedProfileFailBeforeSending() async throws {
        let database = try db()
        let worker = FixtureTransport()
        let service = AgentService(database: database, secrets: FixtureSecrets(), transport: worker)
        let profile = try service.saveProfile(AgentProfile(provider: .lmStudio, model: "local"))
        var note = Note(title: "Exhibit")
        try database.save(note)
        let run = try service.prepare(AgentRequest(prompt: "Check", noteIDs: [note.id]))
        note.body = "An unpublished draft"
        try database.save(note)
        let changed = try await service.execute(run.id)
        XCTAssertEqual(changed.status, .failed)
        XCTAssertTrue(changed.summary.contains("changed"))
        let other = try service.prepare(AgentRequest(prompt: "Try again"))
        try service.deleteProfile(profile.id)
        let missing = try await service.execute(other.id)
        XCTAssertEqual(missing.status, .failed)
        let calls = await worker.calls
        XCTAssertEqual(calls, 0)
    }

    func testCancellationFromAnotherDatabaseConnection() async throws {
        let database = try db()
        let second = try Database(url: database.url)
        let worker = FixtureTransport(delay: .seconds(10))
        let service = AgentService(database: database, secrets: FixtureSecrets(), transport: worker)
        try service.saveProfile(AgentProfile(provider: .llamaCpp, model: "test"))
        let run = try service.prepare(AgentRequest(prompt: "Draft"))
        let execution = Task { try await service.execute(run.id) }
        for _ in 0..<100 {
            if try second.get(AgentRun.self, id: run.id)?.summary == "Working on a draft" { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(try second.get(AgentRun.self, id: run.id)?.summary, "Working on a draft")
        try AgentService(database: second).cancel(run.id)
        let result = try await execution.value
        XCTAssertEqual(result.status, .cancelled)
        XCTAssertTrue(result.output.isEmpty)
        XCTAssertNotNil(result.finishedAt)
    }

    func testExternalHooksAreMonotonicAndNeverReviveCompletedRuns() throws {
        let database = try db()
        let service = AgentService(database: database)
        let item = WorkItem(title: "Publish")
        try database.save(item)
        let run = try service.beginExternal(title: "Review", agent: "Desk", taskID: item.id)
        let blocked = try service.report(id: run.id, status: .blocked, summary: "Choose a date", sequence: 5)
        let stale = try service.report(id: run.id, status: .running, summary: "Drafting", sequence: 2)
        XCTAssertEqual(stale.summary, blocked.summary)
        XCTAssertEqual(stale.status, .blocked)
        XCTAssertThrowsError(try service.report(id: run.id, status: .completed, summary: "Test", sequence: 6,
                                                 usage: AgentUsage(inputTokens: -1)))
        let done = try service.report(id: run.id, status: .completed, summary: "Done", sequence: 7, output: "Approved",
                                      usage: AgentUsage(inputTokens: 100, outputTokens: 30))
        XCTAssertEqual(done.output, "Approved")
        let late = try service.report(id: run.id, status: .running, summary: "Late", sequence: 8)
        XCTAssertEqual(late.status, .completed)
        XCTAssertEqual(late.usage.totalTokens, 130)
        XCTAssertEqual(late.sequence, 7)
        XCTAssertEqual(late.taskID, item.id)
    }

    func testReportsTrackCoverageAndGroupByTaskAndProvider() throws {
        let task = UUID()
        var run = AgentRun(title: "Run", agent: "A", provider: .codex, request: AgentRequest(prompt: "", taskID: task))
        run.status = .completed
        run.usage = AgentUsage(inputTokens: 100, outputTokens: 50, cachedInputTokens: 80)
        var failed = AgentRun(title: "Failed", agent: "B", provider: .omlx)
        failed.status = .failed
        var cost = AgentRun(title: "Priced", agent: "C", provider: .claude)
        cost.status = .completed
        cost.usage = AgentUsage(inputTokens: 50, outputTokens: 100, estimatedCostUSD: 1.25)
        let report = AgentUsageReport(runs: [run, failed, cost])
        XCTAssertEqual(report.totals.runs, 3)
        XCTAssertEqual(report.totals.metered, 2)
        XCTAssertEqual(report.totals.priced, 1)
        XCTAssertEqual(report.totals.estimatedCostUSD, 1.25)
        XCTAssertEqual(report.totals.totalTokens, 300)
        XCTAssertEqual(report.byProvider["omlx"]?.failed, 1)
        XCTAssertEqual(report.byTask[task.uuidString]?.totalTokens, 150)
        XCTAssertEqual(report.byTask["unassigned"]?.runs, 2)
        XCTAssertEqual(report.byDay.count, 1)
    }

    func testCredentialsRemainOutsideDatabaseAndBoundToOrigin() throws {
        let database = try db()
        let keys = FixtureSecrets()
        let service = AgentService(database: database, secrets: keys, transport: FixtureTransport())
        var profile = AgentProfile(provider: .compatible, model: "fixture", endpoint: "https://example.com/client/v1")
        profile = try service.saveProfile(profile, apiKey: "fixture-key")
        XCTAssertEqual(try keys.read(profile), "fixture-key")
        let run = try service.prepare(AgentRequest(prompt: "Draft"))
        let encodedRun = String(decoding: try Database.encoder().encode(run), as: UTF8.self)
        let encodedProfile = String(decoding: try Database.encoder().encode(profile), as: UTF8.self)
        XCTAssertFalse(encodedRun.contains("fixture-key"))
        XCTAssertFalse(encodedProfile.contains("fixture-key"))
        var another = profile
        another.endpoint = "https://other.example.com/client/v1"
        XCTAssertNil(try keys.read(another))
        XCTAssertThrowsError(try service.saveProfile(another))
        XCTAssertThrowsError(try service.saveProfile(profile, apiKey: "test\nheader"))
        try service.deleteProfile(profile.id)
        XCTAssertNil(try keys.read(profile))
        XCTAssertNotNil(try database.get(AgentRun.self, id: run.id))
    }

    func testUnsafeAddressesAndAmbiguousProfilesRejected() throws {
        let database = try db()
        let service = AgentService(database: database, secrets: FixtureSecrets(), transport: FixtureTransport())
        for url in ["http://example.com/v1", "https://user:password@example.com/v1",
                    "https://example.com/v1?key=secret", "file:///tmp/key", "https://example.com/v1#anchor"] {
            XCTAssertThrowsError(try AgentProfile(provider: .compatible, model: "m", endpoint: url).validate())
        }
        XCTAssertThrowsError(try AgentProfile(provider: .llamaCpp, model: "m", endpoint: "https://remote.example.com").validate())
        XCTAssertThrowsError(try AgentProfile(provider: .codex, model: "--foo").validate())
        XCTAssertThrowsError(try service.saveProfile(AgentProfile(provider: .openAI, model: "fixture")))
        XCTAssertThrowsError(try service.message(for: AgentRequest(prompt: "   ")))
        XCTAssertThrowsError(try service.message(for: AgentRequest(prompt: "Try", noteIDs: [UUID()])))
        try service.saveProfile(AgentProfile(provider: .omlx, model: "fixture"))
        try service.saveProfile(AgentProfile(provider: .ollama, model: "fixture"))
        XCTAssertThrowsError(try service.prepare(AgentRequest(prompt: "No explicit connection")))
    }

    func testRecoveryDoesNotInventAnExternalFailure() throws {
        let database = try db()
        let service = AgentService(database: database)
        var abandoned = AgentRun(title: "Draft", agent: "Test", provider: .openAI)
        abandoned.updatedAt = Date().addingTimeInterval(-1200)
        try database.save(abandoned)
        var external = try service.beginExternal(title: "Meeting", agent: "Other")
        external.updatedAt = abandoned.updatedAt
        try database.save(external)
        try service.recoverInterrupted()
        XCTAssertEqual(try database.get(AgentRun.self, id: abandoned.id)?.status, .failed)
        XCTAssertEqual(try database.get(AgentRun.self, id: external.id)?.status, .running)
    }
}
