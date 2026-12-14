import XCTest
@testable import DaymarkCore

private struct TeamTestSecrets: AgentSecrets {
    func read(_ profile: AgentProfile) throws -> String? { throw DaymarkError("Unexpected use of secrets") }
    func set(_ key: String?, for profile: AgentProfile) throws { throw DaymarkError("Unexpected use of secrets") }
}

private actor TeamTestTransport: AgentTransporting {
    private(set) var messages = [String]()
    private(set) var peak = 0
    private var running = 0
    var delay: Duration
    init(delay: Duration) { self.delay = delay }

    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        messages.append(message)
        running += 1
        peak = max(peak, running)
        defer { running -= 1 }
        progress("Reviewing the print schedule")
        try await Task.sleep(for: delay)
        if message.contains("simulate failure") { throw DaymarkError("Fixture failed") }
        return AgentResponse(text: "Start with a proof.\n- Set the trim size\n- Request a quote",
                             model: profile.model, usage: AgentUsage(inputTokens: 27, outputTokens: 13))
    }
}

final class TeamTests: XCTestCase {
    private struct Fixture {
        let service: TeamService
        let transport: TeamTestTransport
        let local: AgentProfile
        let remote: AgentProfile
        let editor: TeamMember
        let reviewer: TeamMember
        let task: WorkItem
        let note: Note

        var db: Database { service.agents.database }
        var draft: TeamDraft {
            TeamDraft(memberIDs: [editor.id, reviewer.id], taskID: task.id, noteIDs: [note.id],
                      noteRecipients: [editor.id], request: "Finish before Thursday")
        }
    }

    private func fixture(delay: Duration = .milliseconds(60)) throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let db = try Database(url: directory.appendingPathComponent("team.sqlite"))
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let transport = TeamTestTransport(delay: delay)
        let agents = AgentService(database: db, secrets: TeamTestSecrets(), transport: transport)
        let service = TeamService(agents: agents)
        let local = try agents.saveProfile(AgentProfile(name: "Studio", provider: .omlx, model: "fixture"))
        let remote = try agents.saveProfile(AgentProfile(provider: .geminiCLI, model: "gemini-4-neon"))
        let editor = try service.save(TeamMember(name: " 인쇄 편집자  ", role: .writer, profileID: local.id,
                                               instructions: "Use plain language", brief: "Outline the order",
                                               summary: .nextAction))
        let reviewer = try service.save(TeamMember(name: "Proof reader", role: .reviewer, profileID: remote.id,
                                                 brief: "Identify issues", summary: .uncertainty))
        var task = WorkItem(title: "Print a field journal")
        task.steps = [Step(title: "Get quotes")]
        task.notes = "Uncoated stock"
        let note = Note(title: "Budget", body: "Private estimate")
        var unrelated = Note(title: "Unselected", body: "Do not include this")
        unrelated.taskID = task.id
        try db.save(task)
        try db.save(note)
        try db.save(unrelated)
        return Fixture(service: service, transport: transport, local: local, remote: remote,
                       editor: editor, reviewer: reviewer, task: task, note: note)
    }

    func testParallelDelegationMatchesPreviewAndPreservesUsage() async throws {
        let f = try fixture()
        let preview = try f.service.preview(f.draft)
        XCTAssertTrue(try f.db.all(AgentRun.self).isEmpty)
        let messages = preview.recipients.map(\.message)
        XCTAssertTrue(messages[0].contains("Private estimate"))
        XCTAssertTrue(messages[0].contains("Use plain language"))
        XCTAssertTrue(messages[0].contains(TeamSummary.nextAction.instruction))
        XCTAssertFalse(messages[1].contains("Private estimate"))
        XCTAssertFalse(messages[1].contains("Use plain language"))
        XCTAssertTrue(messages[1].contains(TeamSummary.uncertainty.instruction))
        XCTAssertTrue(messages.allSatisfy { $0.contains("Uncoated stock") && $0.contains("Finish before Thursday") })
        XCTAssertFalse(messages.contains { $0.contains("Do not include this") })
        let batch = try f.service.prepare(preview)
        XCTAssertEqual(batch.runIDs.count, 2)
        XCTAssertThrowsError(try f.service.prepare(preview))
        let initial = await f.transport.messages
        XCTAssertEqual(initial.count, 0)
        let runs = try await f.service.execute(batch)
        let actual = await f.transport.messages
        let concurrent = await f.transport.peak
        XCTAssertEqual(concurrent, 2)
        XCTAssertEqual(Set(actual), Set(messages))
        XCTAssertEqual(runs.map(\.teamMemberName), ["인쇄 편집자", "Proof reader"])
        XCTAssertEqual(runs.map(\.teamMemberID), f.draft.memberIDs.map { Optional($0) })
        XCTAssertEqual(runs.map(\.agent), ["Studio", "Gemini CLI"])
        XCTAssertTrue(runs.allSatisfy { $0.title == f.draft.request })
        XCTAssertTrue(runs.allSatisfy { $0.teamBatchID == preview.id && $0.status == .completed })
        XCTAssertTrue(runs.allSatisfy { $0.summary == "Start with a proof." })
        XCTAssertEqual(runs[0].noteIDs, [f.note.id])
        XCTAssertTrue(runs[1].noteIDs.isEmpty)
        let report = AgentUsageReport(runs: runs)
        XCTAssertEqual(report.byTask[f.task.id.uuidString]?.totalTokens, 80)
        XCTAssertEqual(report.byConnection["Studio"]?.totalTokens, 40)
        XCTAssertEqual(report.byProvider["gemini-cli"]?.totalTokens, 40)
        XCTAssertEqual(try f.db.get(WorkItem.self, id: f.task.id)?.steps.count, 1)
        try await f.service.execute(batch)
        let executions = await f.transport.messages
        XCTAssertEqual(executions.count, 2)
    }

    func testConnectionAndContextChangesRequireFreshApproval() throws {
        let f = try fixture()
        let connection = try f.service.preview(f.draft)
        var changed = f.remote
        changed.model = "gemini-4-carbon"
        try f.service.agents.saveProfile(changed)
        XCTAssertThrowsError(try f.service.prepare(connection))
        let body = try f.service.preview(f.draft)
        var note = f.note
        note.body = "New estimate"
        try f.db.save(note)
        XCTAssertThrowsError(try f.service.prepare(body))
        let brief = try f.service.preview(f.draft)
        var edited = f.reviewer
        edited.brief = "What risks are missing?"
        try f.service.save(edited, replacing: f.reviewer)
        XCTAssertThrowsError(try f.service.prepare(brief))
        let deleted = try f.service.preview(f.draft)
        try f.db.delete(WorkItem.self, id: f.task.id)
        XCTAssertThrowsError(try f.service.prepare(deleted))
        XCTAssertTrue(try f.db.all(AgentRun.self).isEmpty)
    }

    func testCanonicalUnicodeByteChangeAlsoRequiresReview() throws {
        let f = try fixture()
        var note = f.note
        note.body = "Caf\u{00e9}"
        try f.db.save(note)
        let preview = try f.service.preview(f.draft)
        note.body = "Cafe\u{0301}"
        try f.db.save(note)
        XCTAssertThrowsError(try f.service.prepare(preview))
    }

    func testPostApprovalChangeAffectsOnlyActualNoteRecipient() async throws {
        let f = try fixture()
        let batch = try f.service.prepare(f.service.preview(f.draft))
        var changed = f.note
        changed.body = "New content"
        try f.db.save(changed)
        let runs = try await f.service.execute(batch)
        XCTAssertEqual(runs.map(\.status), [.failed, .completed])
        let messages = await f.transport.messages
        XCTAssertEqual(messages.count, 1)
        XCTAssertFalse(messages[0].contains("Private estimate"))
        XCTAssertFalse(messages[0].contains("New content"))
    }

    func testCancellationAndProviderFailureStayIndependent() async throws {
        let f = try fixture()
        let cancelled = try f.service.prepare(f.service.preview(f.draft))
        try f.service.agents.cancel(cancelled.runIDs[0])
        let one = try await f.service.execute(cancelled)
        XCTAssertEqual(one.map(\.status), [.cancelled, .completed])
        var bad = f.reviewer
        bad.instructions = "simulate failure"
        try f.service.save(bad, replacing: f.reviewer)
        let failed = try f.service.prepare(f.service.preview(f.draft))
        let two = try await f.service.execute(failed)
        XCTAssertEqual(two.map(\.status), [.completed, .failed])
        XCTAssertEqual(two[1].summary, "Fixture failed")
    }

    func testEachLiveSummaryIsVisibleInAnotherConnection() async throws {
        let f = try fixture(delay: .milliseconds(900))
        let batch = try f.service.prepare(f.service.preview(f.draft))
        let reader = try Database(url: f.db.url)
        let worker = Task { try await f.service.execute(batch) }
        var working: [AgentRun] = []
        for _ in 0..<200 {
            working = try reader.all(AgentRun.self).filter { $0.status == .running && $0.summary == "Reviewing the print schedule" }
            if working.count == 2 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(Set(working.compactMap(\.teamMemberID)), Set(f.draft.memberIDs))
        try AgentService(database: reader).cancel(batch.runIDs[1])
        let final = try await worker.value
        XCTAssertEqual(final.map(\.status), [.completed, .cancelled])
        XCTAssertTrue(final[1].output.isEmpty)
    }

    func testMemberChangesAndDeletionRetainHistory() throws {
        let f = try fixture()
        var member = f.editor
        member.name = "proof READER"
        XCTAssertThrowsError(try f.service.save(member, replacing: f.editor))
        member.name = "\n"
        XCTAssertThrowsError(try f.service.save(member, replacing: f.editor))
        member.name = "Book designer"
        let batch = try f.service.prepare(f.service.preview(f.draft))
        try f.service.save(member, replacing: f.editor)
        XCTAssertThrowsError(try f.service.remove(f.editor))
        XCTAssertThrowsError(try f.service.save(f.editor, replacing: f.editor))
        try f.service.remove(member)
        XCTAssertEqual(try f.db.get(AgentRun.self, id: batch.runIDs[0])?.teamMemberName, f.editor.name)
        XCTAssertNotNil(try f.db.get(AgentProfile.self, id: member.profileID))
        XCTAssertThrowsError(try f.service.preview(f.draft))
        try f.service.agents.deleteProfile(f.remote.id)
        XCTAssertThrowsError(try f.service.preview(TeamDraft(memberIDs: [f.reviewer.id])))
    }

    func testSelectionAndSharingBounds() throws {
        let f = try fixture()
        for ids in [[], [f.editor.id, f.editor.id], (0...TeamService.recipientLimit).map { _ in UUID() }] {
            XCTAssertThrowsError(try f.service.preview(TeamDraft(memberIDs: ids)))
        }
        var draft = f.draft
        draft.noteRecipients = []
        XCTAssertThrowsError(try f.service.preview(draft))
        draft.noteRecipients = [UUID()]
        XCTAssertThrowsError(try f.service.preview(draft))
        draft = f.draft
        draft.noteIDs.append(f.note.id)
        XCTAssertThrowsError(try f.service.preview(draft))
        draft = f.draft
        draft.request = String(repeating: "x", count: 6001)
        XCTAssertThrowsError(try f.service.preview(draft))
    }
}
