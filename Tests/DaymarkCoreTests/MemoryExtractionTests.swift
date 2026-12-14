import XCTest
@testable import DaymarkCore

private struct ExtractionSecrets: AgentSecrets {
    var beforeLookup: (@Sendable () throws -> Void)?
    func read(_ profile: AgentProfile) throws -> String? {
        guard let beforeLookup else { throw DaymarkError("Unexpected credential lookup") }
        try beforeLookup()
        return "test-only-value"
    }
    func set(_ key: String?, for profile: AgentProfile) throws { throw DaymarkError("Unexpected credential write") }
}

private actor ExtractionTransport: AgentTransporting {
    private(set) var messages = [String]()
    private(set) var receivedKey = false
    let answer: String
    let action: (@Sendable () throws -> Void)?

    init(answer: String, action: (@Sendable () throws -> Void)? = nil) {
        self.answer = answer
        self.action = action
    }

    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        messages.append(message)
        receivedKey = key != nil
        progress("PRIVATE_PROGRESS \(message)")
        try action?()
        return AgentResponse(text: answer, model: "PRIVATE_MODEL_METADATA",
                             usage: AgentUsage(inputTokens: 102, outputTokens: 31))
    }
}

private struct ExtractionSwitches: Record {
    static let kind = "preferences"
    var id = UUID()
    let disabled: [String]
}

final class MemoryExtractionTests: XCTestCase {
    private let sentence = "At the summit, Juniper named Mira as its sole owner."
    private let secondLine = "PRIVATE_FOLLOWING_LINE"
    private let answer = """
        {"relationships":[{"passage":1,"subject":"Juniper","predicate":"has_owner","object":"Mira",
        "category":"semantic","negated":false,"quote":"Juniper named Mira as its sole owner."}]}
        """

    private func workspace() throws -> (MemoryService, AgentProfile, Note, MemoryFact, MemoryExtraction.Passage) {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: temporary) }
        let database = try Database(url: temporary.appendingPathComponent("Extract.sqlite"))
        let memory = MemoryService(database: database)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = Set(MemoryProvider.allCases)
        policy.embedding = .init(provider: .off)
        policy.allowTools = true
        policy.autoBrief = true
        try memory.configure(policy)
        let profile = AgentProfile(name: "Sample", provider: .llamaCpp, model: "review-engine")
        try database.save(profile)
        let note = Note(title: "PRIVATE_TITLE", body: sentence + "\n" + secondLine)
        try database.save(note)
        let fact = try XCTUnwrap(memory.timeline().first { $0.evidence.first?.quote == sentence })
        let page = try memory.extractionPassages(for: fact, source: .init(note))
        let evidence = try XCTUnwrap(page.passages.first)
        XCTAssertEqual(evidence.evidence.quote, sentence)
        return (memory, profile, note, fact, evidence)
    }

    func testOptInPreviewAndProposalsOnly() async throws {
        let (memory, profile, note, fact, passage) = try workspace()
        let database = memory.database
        let transport = ExtractionTransport(answer: answer)
        let agent = AgentService(database: database, secrets: ExtractionSecrets(), transport: transport)
        let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        XCTAssertEqual(request.destination, "http://127.0.0.1:8080/v1/chat/completions")
        XCTAssertTrue(request.message.contains(sentence))
        for hidden in [note.title, secondLine, note.id.uuidString, fact.id, profile.id.uuidString, passage.evidence.revision] {
            XCTAssertFalse(request.message.contains(hidden))
            XCTAssertFalse(request.payload.contains(hidden))
        }
        do { _ = try await agent.extractRelationships(request); XCTFail("No consent") } catch {}
        XCTAssertTrue(try database.all(AgentRun.self).isEmpty)
        let reply = try await agent.extractRelationships(request, approved: true)
        do { _ = try await agent.extractRelationships(request, approved: true); XCTFail("Reused preview") } catch {}
        let messages = await transport.messages
        XCTAssertEqual(messages, [request.message])
        let run = try XCTUnwrap(database.all(AgentRun.self).first)
        XCTAssertEqual(run.status, .completed)
        XCTAssertEqual(run.memoryExtraction, true)
        XCTAssertTrue(run.prompt.isEmpty && run.output.isEmpty && run.noteIDs.isEmpty)
        XCTAssertEqual(run.usage.totalTokens, 133)
        let encoded = String(decoding: try Database.encoder().encode(run), as: UTF8.self)
        for hidden in ["PRIVATE", "Juniper", "Mira", note.id.uuidString, passage.evidence.revision] {
            XCTAssertFalse(encoded.contains(hidden))
        }
        XCTAssertEqual(reply.suggestions.count, 1)
        XCTAssertTrue(try database.all(MemoryEntry.self).isEmpty)
        let review = try memory.reviewExtraction(reply)
        let selection = try XCTUnwrap(review.rows.first)
        XCTAssertEqual(selection.suggestion.excerpt, "Juniper named Mira as its sole owner.")
        XCTAssertTrue(selection.eligible)
        XCTAssertThrowsError(try memory.saveExtraction(review, keeping: []))
        XCTAssertThrowsError(try memory.saveExtraction(review, keeping: [selection.id, UUID()]))
        let chosen = try memory.saveExtraction(review, keeping: [selection.id])
        XCTAssertEqual(chosen.count, 1)
        XCTAssertEqual(chosen[0].method, .model)
        XCTAssertEqual(chosen[0].runID, run.id)
        XCTAssertEqual(chosen[0].citation, passage.evidence)
        let proposed = try XCTUnwrap(memory.timeline(filter: .pending).first)
        XCTAssertEqual(proposed.statement, "Juniper has owner Mira")
        XCTAssertEqual(proposed.method, .model)
        XCTAssertEqual(proposed.trust, .proposal)
        XCTAssertEqual(proposed.evidence.first?.quote, sentence)
        XCTAssertEqual(proposed.evidence.first?.source.id, note.id)
        XCTAssertThrowsError(try memory.saveExtraction(review, keeping: [selection.id]))
        XCTAssertEqual(try memory.reviewExtraction(reply).rows.first?.duplicate, true)
        let session = try await memory.retrieve(.init("Juniper", session: true))
        XCTAssertFalse(session.facts.contains(where: { $0.id == proposed.id }))
        try memory.review(proposed, as: .confirm)
        XCTAssertEqual(try memory.fact(proposed.id).trust, .confirmed)
        XCTAssertEqual(try memory.reviewExtraction(reply).rows.first?.duplicate, true)
        try database.delete(Note.self, id: note.id)
        XCTAssertThrowsError(try memory.fact(proposed.id))
        XCTAssertThrowsError(try memory.reviewExtraction(reply))
        XCTAssertTrue(try memory.entities(named: "Mira").isEmpty)
    }

    func testHTTPAndCLIAdaptersPreviewAndDelivery() async throws {
        let (memory, _, note, fact, passage) = try workspace()
        for provider in AgentProvider.allCases where provider != .external {
            let transport = ExtractionTransport(answer: answer)
            let service = AgentService(database: memory.database, secrets: ExtractionSecrets(beforeLookup: {}), transport: transport)
            var profile = AgentProfile(provider: provider, model: provider.offersGemini ? "gemini-4-carbon" : "model",
                                       endpoint: provider == .compatible ? "https://model.invalid/v1" : nil)
            profile.hasKey = provider.requiresKey
            try memory.database.save(profile)
            let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
            XCTAssertTrue((request.arguments ?? request.payload).contains(profile.model))
            XCTAssertFalse(request.payload.contains("test-only-value"))
            XCTAssertFalse(request.payload.contains(note.title))
            if provider.isCLI {
                let expected = try AgentCLI.standardInput(request.message, provider: provider)
                XCTAssertEqual(Data(request.payload.utf8), expected)
                let arguments = try XCTUnwrap(request.arguments)
                XCTAssertEqual(try JSONDecoder().decode([String].self, from: Data(arguments.utf8)), try AgentCLI.arguments(profile))
            } else {
                let actual = try AgentTransport.request(profile: profile, key: nil, message: request.message)
                XCTAssertEqual(actual.url?.absoluteString, request.destination)
                XCTAssertEqual(actual.httpBody, Data(request.payload.utf8))
                XCTAssertNil(request.arguments)
            }
            let reply = try await service.extractRelationships(request, approved: true)
            let received = await transport.messages
            let gotKey = await transport.receivedKey
            XCTAssertEqual(received, [request.message])
            XCTAssertEqual(gotKey, provider.requiresKey)
            XCTAssertEqual(reply.run.model, profile.model)
            XCTAssertEqual(try memory.reviewExtraction(reply).rows.count, 1)
        }
    }

    func testProviderOutputIsUntrusted() async throws {
        let (memory, profile, _, fact, passage) = try workspace()
        let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        let item = #"{"passage":1,"subject":"Juniper","predicate":"has_owner","object":"Mira","category":"semantic","negated":false,"quote":"Juniper named Mira as its sole owner."}"#
        let bad = [
            item.replacingOccurrences(of: "named", with: "selected"),
            item.replacingOccurrences(of: #""Mira""#, with: #""Mimi""#),
            item.replacingOccurrences(of: "has_owner", with: "save_now"),
            item.replacingOccurrences(of: "semantic", with: "confirmed"),
            item.replacingOccurrences(of: ":1,", with: ":2,"),
            item.replacingOccurrences(of: ":1,", with: ":true,"),
            item.replacingOccurrences(of: "false", with: "1"),
            item.replacingOccurrences(of: #""passage""#, with: #""trust":"confirmed","passage""#),
            item.replacingOccurrences(of: #""Juniper""#, with: #""Juniper\u202e""#),
            "null", item
        ]
        let list = (bad + [item]).joined(separator: ",")
        let response = try MemoryExtraction.decode("{\"relationships\":[\(list)]}", request: request)
        XCTAssertEqual(response.suggestions.count, 1)
        XCTAssertEqual(response.discarded, bad.count)
        for invalid in ["{}", "Do a task. \(answer)", #"{"relationships":[],"extra":true}"#,
                        String(repeating: "x", count: 65_537), "{\"relationships\":[\(list),\(item)]}"] {
            XCTAssertThrowsError(try MemoryExtraction.decode(invalid, request: request))
        }
        XCTAssertNil(MemoryExtraction.range(of: "cafe\u{301}", in: "café"))
        XCTAssertNil(MemoryExtraction.range(of: "e", in: "e\u{301}"))
        let agent = AgentService(database: memory.database, secrets: ExtractionSecrets(),
                                transport: ExtractionTransport(answer: "PRIVATE_MALFORMED"))
        do { _ = try await agent.extractRelationships(request, approved: true); XCTFail("Malformed") }
        catch { XCTAssertFalse(error.localizedDescription.contains("PRIVATE")) }
        let run = try XCTUnwrap(memory.database.all(AgentRun.self).first)
        XCTAssertEqual(run.status, .failed)
        XCTAssertEqual(run.usage.totalTokens, 133)
        XCTAssertFalse(String(decoding: try Database.encoder().encode(run), as: UTF8.self).contains("PRIVATE"))
    }

    func testProjectIsolationAndPrivateSources() async throws {
        let (memory, profile, note, fact, passage) = try workspace()
        let db = memory.database
        let project = Project(name: "Forest")
        try db.save(project)
        var task = WorkItem(title: "Garden")
        task.notes = "PRIVATE_PROJECT"
        task.projectID = project.id
        try db.save(task)
        var privateNote = Note(title: "PRIVATE_TAG", body: "PRIVATE_TAG")
        privateNote.tags = ["비공개"]
        try db.save(privateNote)
        let secret = Note(title: "PRIVATE_TOKEN", body: "api_key: ABCDEFGH")
        try db.save(secret)
        var diary = DiaryEntry(day: Date())
        diary.text = "PRIVATE_DIARY"
        try db.save(diary)
        let rows = try memory.extractionSources(for: fact, matching: "")
        XCTAssertEqual(rows.map(\.key), [.init(note)])
        for key in [MemorySourceKey(task), .init(privateNote), .init(secret), .init(diary)] {
            XCTAssertTrue(try memory.extractionPassages(for: fact, source: key).passages.isEmpty)
        }
        let other = try XCTUnwrap(memory.timeline(project: project.id).first)
        let external = try XCTUnwrap(memory.extractionPassages(for: other, source: .init(task)).passages.first)
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: [passage, external], profile: profile))
        XCTAssertThrowsError(try memory.previewExtraction(for: other, passages: [passage], profile: profile))
        let tools = MemoryService(database: db, access: .tools)
        let assistant = MemoryService(database: db, access: .assistant)
        for access in [tools, assistant] {
            XCTAssertThrowsError(try access.extractionSources(for: fact, matching: ""))
            XCTAssertThrowsError(try access.extractionPassages(for: fact, source: .init(note)))
            XCTAssertThrowsError(try access.previewExtraction(for: fact, passages: [passage], profile: profile))
        }
        let original = try MemoryPolicy.current(db)
        try memory.configure(original.allow(db.memoryPermission(for: .init(diary))))
        let personal = try XCTUnwrap(memory.extractionPassages(for: fact, source: .init(diary)).passages.first)
        XCTAssertEqual(personal.evidence.quote, diary.text)
        let request = try memory.previewExtraction(for: fact, passages: [personal], profile: profile)
        diary.text = "Changed"
        try db.save(diary)
        let transport = ExtractionTransport(answer: answer)
        let agent = AgentService(database: db, secrets: ExtractionSecrets(), transport: transport)
        do { _ = try await agent.extractRelationships(request, approved: true); XCTFail("Edited diary") } catch {}
        let received = await transport.messages
        XCTAssertTrue(received.isEmpty)
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: [personal], profile: profile))
        try db.save(ExtractionSwitches(disabled: ["agents"]))
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: [passage], profile: profile))
        try db.save(ExtractionSwitches(disabled: ["library"]))
        XCTAssertThrowsError(try memory.extractionPassages(for: fact, source: .init(note)))
    }

    func testCredentialLookupRevocationAndStaleProfile() async throws {
        let (memory, _, note, fact, passage) = try workspace()
        let db = memory.database
        var profile = AgentProfile(provider: .openAI, model: "model")
        profile.hasKey = true
        try db.save(profile)
        let transport = ExtractionTransport(answer: answer)
        let secrets = ExtractionSecrets {
            let other = try Database(url: db.url)
            try other.delete(Note.self, id: note.id)
        }
        let agent = AgentService(database: db, secrets: secrets, transport: transport)
        let previous = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        try db.save(profile)
        do { _ = try await agent.extractRelationships(previous, approved: true); XCTFail("Replaced connection") } catch {}
        XCTAssertTrue(try db.all(AgentRun.self).isEmpty)
        let current = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        do { _ = try await agent.extractRelationships(current, approved: true); XCTFail("Revoked during lookup") } catch {}
        let received = await transport.messages
        XCTAssertTrue(received.isEmpty)
        XCTAssertEqual(try db.all(AgentRun.self).first?.status, .failed)
        XCTAssertNil(try db.get(Note.self, id: note.id))
    }

    func testRevocationDuringFlightAndErrorRedaction() async throws {
        let (memory, profile, note, fact, passage) = try workspace()
        let db = memory.database
        let throwing = ExtractionTransport(answer: answer) { throw DaymarkError("REPLY_ECHO \(note.body)") }
        let service = AgentService(database: db, secrets: ExtractionSecrets(), transport: throwing)
        let first = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        do { _ = try await service.extractRelationships(first, approved: true); XCTFail("Transport failure") }
        catch { XCTAssertFalse(error.localizedDescription.contains("REPLY_ECHO")) }
        let removing = ExtractionTransport(answer: answer) {
            try db.save(ExtractionSwitches(disabled: ["memory"]))
        }
        let other = AgentService(database: db, secrets: ExtractionSecrets(), transport: removing)
        let second = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        do { _ = try await other.extractRelationships(second, approved: true); XCTFail("Revoked before reply") } catch {}
        let records = try db.all(AgentRun.self)
        XCTAssertEqual(records.map(\.status), [.failed, .failed])
        XCTAssertEqual(records.first?.usage.totalTokens, 133)
        let data = String(decoding: try Database.encoder().encode(records), as: UTF8.self)
        for secret in ["REPLY_ECHO", "PRIVATE", "Juniper", "Mira"] { XCTAssertFalse(data.contains(secret)) }
        XCTAssertTrue(try db.all(MemoryEntry.self).isEmpty)
    }

    func testRunCancellationDoesNotSaveResponse() async throws {
        let (memory, profile, _, fact, passage) = try workspace()
        let db = memory.database
        let cancelling = ExtractionTransport(answer: answer) {
            let id = try XCTUnwrap(db.all(AgentRun.self).first?.id)
            _ = try AgentService(database: db, secrets: ExtractionSecrets(), transport: ExtractionTransport(answer: "")).cancel(id)
        }
        let agent = AgentService(database: db, secrets: ExtractionSecrets(), transport: cancelling)
        let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        do { _ = try await agent.extractRelationships(request, approved: true); XCTFail("Cancelled") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try db.all(AgentRun.self).first?.status, .cancelled)
        XCTAssertTrue(try db.all(MemoryEntry.self).isEmpty)
    }

    func testKoreanEditingAndIndependentSources() async throws {
        let (memory, profile, _, fact, _) = try workspace()
        let db = memory.database
        let korean = "해오름의 기록 보관 담당은 현수로 정해졌다."
        let second = "기록 보관 건은 해오름 팀과 현수가 담당한다."
        let a = Note(title: "회의 기록", body: korean)
        let b = try MemoryFile(name: "정리.md", text: second)
        try db.save(a)
        try db.save(b)
        let first = try XCTUnwrap(memory.extractionPassages(for: fact, source: .init(a), matching: "담당").passages.first)
        let next = try XCTUnwrap(memory.extractionPassages(for: fact, source: .init(b)).passages.first)
        XCTAssertEqual(try memory.extractionSources(for: fact, matching: "회의").first?.key, .init(a))
        let request = try memory.previewExtraction(for: fact, passages: [first, next], profile: profile)
        let response = """
        {"relationships":[
          {"passage":1,"subject":"해오름","object":"현수","predicate":"works_with","category":"episodic","quote":"\(korean)","negated":false},
          {"passage":2,"subject":"해오름","object":"현수","predicate":"has_owner","category":"semantic","quote":"\(second)","negated":false}
        ]}
        """
        let transport = ExtractionTransport(answer: response)
        let agent = AgentService(database: db, secrets: ExtractionSecrets(), transport: transport)
        let reply = try await agent.extractRelationships(request, approved: true)
        XCTAssertEqual(reply.suggestions.count, 2)
        var edits = reply.suggestions
        edits[0].object = "다른 사람"
        let bad = try memory.reviewExtraction(reply, edits: edits)
        XCTAssertFalse(bad.rows[0].eligible)
        XCTAssertThrowsError(try memory.saveExtraction(bad, keeping: Set(bad.rows.map(\.id))))
        XCTAssertTrue(try db.all(MemoryEntry.self).isEmpty)
        edits[0].object = "현수"
        edits[0].predicate = .hasOwner
        let mixed = try memory.reviewExtraction(reply, edits: edits)
        let both = Set(mixed.rows.map(\.id))
        XCTAssertTrue(mixed.categoryConflict(keeping: both))
        XCTAssertFalse(mixed.categoryConflict(keeping: [edits[0].id]))
        XCTAssertThrowsError(try memory.saveExtraction(mixed, keeping: both))
        XCTAssertTrue(try db.all(MemoryEntry.self).isEmpty)
        edits[0].category = .semantic
        let review = try memory.reviewExtraction(reply, edits: edits)
        XCTAssertTrue(review.rows.allSatisfy(\.eligible))
        XCTAssertEqual(try memory.saveExtraction(review, keeping: Set(review.rows.map(\.id))).count, 2)
        let row = try XCTUnwrap(memory.timeline(filter: .pending).first { $0.subject.name == "해오름" })
        XCTAssertEqual(row.evidenceCount, 2)
        XCTAssertEqual(row.trust, .proposal)
        XCTAssertEqual(row.predicate.rawValue, "has_owner")
        XCTAssertEqual(row.object.name, "현수")
        try memory.configure(MemoryPolicy.current(db).excluding(.init(a)))
        XCTAssertEqual(try memory.fact(row.id).evidenceCount, 1)
        XCTAssertEqual(try memory.fact(row.id).evidence.first?.source.id, b.id)
        try db.delete(MemoryFile.self, id: b.id)
        XCTAssertThrowsError(try memory.fact(row.id))
    }

    func testConflictWarningsAndConcurrentChange() async throws {
        let (memory, profile, _, fact, passage) = try workspace()
        let db = memory.database
        let transport = ExtractionTransport(answer: answer)
        let agent = AgentService(database: db, secrets: ExtractionSecrets(), transport: transport)
        let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        let reply = try await agent.extractRelationships(request, approved: true)
        let first = try memory.reviewExtraction(reply)
        let selection = Set(first.rows.map(\.id))
        XCTAssertTrue(first.rows[0].conflicts.isEmpty)
        let concurrent = MemoryService(database: try Database(url: db.url))
        try concurrent.add(.init(subject: "Juniper", predicate: "has_owner", object: "Alex", category: .semantic))
        XCTAssertThrowsError(try memory.saveExtraction(first, keeping: selection))
        let retry = try memory.reviewExtraction(reply)
        XCTAssertEqual(retry.rows[0].subjectMatch?.name, "Juniper")
        XCTAssertEqual(retry.rows[0].conflicts.map(\.object.name), ["Alex"])
        XCTAssertTrue(retry.rows[0].eligible)
        try memory.saveExtraction(retry, keeping: selection)
        XCTAssertEqual(try memory.contradictions().count, 1)
        let proposal = try XCTUnwrap(memory.timeline(filter: .pending).first)
        try memory.review(proposal, as: .forget)
        XCTAssertThrowsError(try memory.fact(proposal.id))
        let forgotten = try memory.reviewExtraction(reply)
        XCTAssertFalse(forgotten.rows[0].eligible)
        XCTAssertThrowsError(try memory.saveExtraction(forgotten, keeping: selection))
    }

    func testAliasesCompetingClaimsAndChoosingOne() async throws {
        let (memory, profile, _, fact, passage) = try workspace()
        try memory.add(.init(subject: "Juniper", predicate: "uses", object: "Wood", category: .semantic))
        try memory.add(.init(subject: "Cedar", predicate: "uses", object: "Steel", category: .semantic))
        let before = try XCTUnwrap(memory.entities(named: "Juniper").first)
        let after = try XCTUnwrap(memory.entities(named: "Cedar").first)
        try memory.merge(before, into: after)
        let second = Note(title: "Another note", body: "For Juniper the owner was Alex.")
        try memory.database.save(second)
        let other = try XCTUnwrap(memory.extractionPassages(for: fact, source: .init(second)).passages.first)
        let content = """
        {"relationships":[
          {"passage":1,"subject":"Juniper","object":"Mira","predicate":"has_owner","category":"semantic","quote":"\(sentence)","negated":false},
          {"passage":2,"subject":"Juniper","object":"Alex","predicate":"has_owner","category":"semantic","quote":"\(second.body)","negated":false}
        ]}
        """
        let transport = ExtractionTransport(answer: content)
        let agent = AgentService(database: memory.database, secrets: ExtractionSecrets(), transport: transport)
        let request = try memory.previewExtraction(for: fact, passages: [passage, other], profile: profile)
        XCTAssertFalse(request.message.contains("Cedar"))
        let reply = try await agent.extractRelationships(request, approved: true)
        let review = try memory.reviewExtraction(reply)
        XCTAssertEqual(review.rows.count, 2)
        XCTAssertTrue(review.rows.allSatisfy(\.competingSuggestions))
        XCTAssertTrue(review.rows.allSatisfy { $0.subjectMatch?.name == "Cedar" })
        let kept = try memory.saveExtraction(review, keeping: [review.rows[1].id])
        XCTAssertEqual(kept.map(\.object), ["Alex"])
        XCTAssertEqual(try memory.timeline(filter: .pending).map(\.subject.id), [after.id])
        XCTAssertTrue(try memory.entities(named: "Mira").isEmpty)
    }

    func testStaleReviewCannotBeSaved() async throws {
        for mutation in 0..<4 {
            let (memory, profile, note, fact, passage) = try workspace()
            let db = memory.database
            let transport = ExtractionTransport(answer: answer)
            let agent = AgentService(database: db, secrets: ExtractionSecrets(), transport: transport)
            let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
            let reply = try await agent.extractRelationships(request, approved: true)
            let control = try memory.reviewExtraction(reply)
            let tools = MemoryService(database: db, access: .tools)
            let selected = Set(control.rows.map(\.id))
            XCTAssertThrowsError(try tools.reviewExtraction(reply))
            XCTAssertThrowsError(try tools.saveExtraction(control, keeping: selected))
            switch mutation {
            case 0: try db.save(profile)
            case 1: try db.delete(AgentRun.self, id: reply.run.id)
            case 2: try memory.configure(MemoryPolicy.current(db).excluding(.init(note)))
            default:
                var edited = note
                edited.body += "\nAnother line"
                try db.save(edited)
            }
            XCTAssertThrowsError(try memory.saveExtraction(control, keeping: selected))
            XCTAssertTrue(try db.all(MemoryEntry.self).isEmpty)
        }
    }

    func testPromptBoundsAndPassagePagination() throws {
        let (memory, profile, _, fact, passage) = try workspace()
        let lines = (1...63).map { "Line \($0) addressed to @file today" }
        let document = Note(title: "Messages", body: lines.joined(separator: "\n"))
        try memory.database.save(document)
        let first = try memory.extractionPassages(for: fact, source: .init(document))
        let last = try memory.extractionPassages(for: fact, source: .init(document), offset: 48)
        XCTAssertTrue(first.hasMore)
        XCTAssertFalse(last.hasMore)
        XCTAssertEqual(first.passages.count, 24)
        XCTAssertEqual(last.passages.count, 15)
        XCTAssertEqual(last.passages[0].evidence.quote, lines[48])
        let selected = try memory.extractionPassages(for: fact, source: .init(document), matching: "line 50")
        XCTAssertEqual(selected.passages.count, 1)
        XCTAssertEqual(selected.passages.first?.evidence.location, "body line 50")
        let count = MemoryExtraction.passageLimit
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: [], profile: profile))
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: [passage, passage], profile: profile))
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: Array(first.passages.prefix(count + 1)), profile: profile))
        let preview = try memory.previewExtraction(for: fact, passages: Array(first.passages.prefix(count)), profile: profile)
        XCTAssertFalse(preview.message.contains("@file"))
        XCTAssertTrue(preview.message.contains("\\u0040file"))
        let long = Note(title: "Korean", body: String(repeating: String(repeating: "토", count: 820) + "\n", count: 6))
        try memory.database.save(long)
        let korean = try memory.extractionPassages(for: fact, source: .init(long))
        XCTAssertEqual(korean.passages.count, 6)
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: korean.passages, profile: profile))
        let invisible = Note(title: "Hidden marks", body: "Juniper \u{202E} Mira")
        try memory.database.save(invisible)
        let line = try memory.extractionPassages(for: fact, source: .init(invisible))
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: line.passages, profile: profile))
    }

    func testLaterIndependentEvidenceDoesNotAlterReviewedClaims() async throws {
        let (memory, profile, _, fact, passage) = try workspace()
        let db = memory.database
        let transport = ExtractionTransport(answer: answer)
        let agent = AgentService(database: db, secrets: ExtractionSecrets(), transport: transport)
        func propose(_ input: MemoryExtraction.Passage) async throws -> MemoryExtraction.Review {
            let request = try memory.previewExtraction(for: fact, passages: [input], profile: profile)
            return try memory.reviewExtraction(await agent.extractRelationships(request, approved: true))
        }
        let initial = try await propose(passage)
        try memory.saveExtraction(initial, keeping: [initial.rows[0].id])
        let other = Note(title: "Secondary source", body: sentence)
        try db.save(other)
        let next = try XCTUnwrap(memory.extractionPassages(for: fact, source: .init(other)).passages.first)
        let additional = try await propose(next)
        let item = additional.rows[0]
        XCTAssertEqual(item.supports?.evidenceCount, 1)
        XCTAssertTrue(item.eligible)
        try memory.saveExtraction(additional, keeping: [item.id])
        let proposal = try XCTUnwrap(memory.timeline(filter: .pending).first)
        XCTAssertEqual(proposal.evidenceCount, 2)
        XCTAssertEqual(proposal.trust, .proposal)
        try memory.review(proposal, as: .confirm)
        let third = Note(title: "Another account", body: sentence)
        try db.save(third)
        let thirdInput = try XCTUnwrap(memory.extractionPassages(for: fact, source: .init(third)).passages.first)
        let blocked = try await propose(thirdInput)
        XCTAssertTrue(blocked.rows[0].duplicate)
        XCTAssertThrowsError(try memory.saveExtraction(blocked, keeping: [blocked.rows[0].id]))
        let current = try memory.fact(proposal.id)
        XCTAssertEqual(current.trust, .confirmed)
        XCTAssertEqual(current.evidenceCount, 2)
    }

    func testSeparateNamesAndReadableConnectionRequired() throws {
        let (memory, profile, _, fact, passage) = try workspace()
        var hidden = profile
        hidden.name = "Studio\u{202e}invalid"
        try memory.database.save(hidden)
        XCTAssertThrowsError(try memory.previewExtraction(for: fact, passages: [passage], profile: hidden))
        let partial = MemoryExtraction.Suggestion(id: UUID(), passage: passage, excerpt: sentence,
            subject: "Juniper", predicate: .hasOwner, object: "Mir", category: .semantic, negated: false)
        XCTAssertNotNil(MemoryExtraction.issue(partial))
        var overlap = partial
        overlap.subject = "Juniper named Mira"
        overlap.object = "Mira"
        XCTAssertNotNil(MemoryExtraction.issue(overlap))
        overlap.subject = "Juniper"
        XCTAssertNil(MemoryExtraction.issue(overlap))
    }

    func testRelatedPassagesStayLocalAndRespectScope() throws {
        let (memory, profile, _, fact, passage) = try workspace()
        let db = memory.database
        let linked = Note(title: "Second account", body: "Juniper uses Slate.")
        let text = Note(title: "Meeting record", body: "Mira attended on Friday.")
        let unrelated = Note(title: "Travel", body: "The parking lot was full.")
        var hidden = Note(title: "Private", body: "Juniper uses Granite.")
        hidden.tags = ["private"]
        try db.save(linked)
        try db.save(text)
        try db.save(unrelated)
        try db.save(hidden)
        let hits = try memory.relatedExtractionPassages(for: fact)
        XCTAssertEqual(Set(hits.map(\.passage.evidence.source.id)), [linked.id, text.id])
        XCTAssertEqual(hits.count, 2)
        XCTAssertTrue(hits.allSatisfy { !$0.reasons.isEmpty && !$0.reasons.contains(.meaning) })
        XCTAssertTrue(hits.contains { $0.passage.evidence.source.id == linked.id && $0.reasons.contains(.shared) })
        XCTAssertTrue(hits.contains { $0.passage.evidence.source.id == text.id && $0.reasons.contains(.words) })
        XCTAssertTrue(try db.all(AgentRun.self).isEmpty)
        XCTAssertTrue(try memory.receipts().isEmpty)
        let other = try XCTUnwrap(hits.first { $0.passage.evidence.source.id == linked.id })
        let request = try memory.previewExtraction(for: fact, passages: [passage, other.passage], profile: profile)
        XCTAssertTrue(request.message.contains(linked.body))
        XCTAssertFalse(request.message.contains(text.body))
        XCTAssertFalse(request.payload.contains(hidden.body))
        let project = Project(name: "Second project")
        try db.save(project)
        var first = WorkItem(title: "Juniper team")
        first.projectID = project.id
        first.notes = "Juniper uses Granite."
        var second = WorkItem(title: "Material plan")
        second.projectID = project.id
        second.notes = "Mira recommended Juniper."
        try db.save(first)
        try db.save(second)
        let mixed = try memory.relatedExtractionPassages(for: fact)
        XCTAssertEqual(Set(mixed.map(\.passage.evidence.source.id)), [linked.id, text.id])
        let assigned = try XCTUnwrap(memory.timeline(project: project.id).first { $0.evidence.first?.quote == first.notes })
        let projectHits = try memory.relatedExtractionPassages(for: assigned)
        XCTAssertTrue(projectHits.contains(where: { $0.passage.evidence.source.id == second.id }))
        XCTAssertFalse(projectHits.contains(where: { [linked.id, text.id].contains($0.passage.evidence.source.id) }))
        try memory.configure(MemoryPolicy.current(db).excluding(.init(linked)))
        XCTAssertThrowsError(try memory.validateExtractionPreview(request))
        XCTAssertEqual(try memory.relatedExtractionPassages(for: fact).map(\.passage.evidence.source.id), [text.id])
        for scoped in [MemoryService(database: db, access: .tools), MemoryService(database: db, access: .assistant)] {
            XCTAssertThrowsError(try scoped.relatedExtractionPassages(for: fact))
        }
    }

    func testDistinctProposalsCanShareAnExactCitation() async throws {
        let (memory, profile, _, fact, passage) = try workspace()
        let response = """
        {"relationships":[
          {"passage":1,"subject":"Juniper","object":"Mira","predicate":"has_owner","category":"semantic","quote":"\(sentence)","negated":false},
          {"passage":1,"subject":"Mira","object":"Juniper","predicate":"works_with","category":"semantic","quote":"\(sentence)","negated":false}
        ]}
        """
        let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        let service = AgentService(database: memory.database, secrets: ExtractionSecrets(), transport: ExtractionTransport(answer: response))
        let reply = try await service.extractRelationships(request, approved: true)
        let review = try memory.reviewExtraction(reply)
        let saved = try memory.saveExtraction(review, keeping: Set(review.rows.map(\.id)))
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved.map(\.citation), [passage.evidence, passage.evidence])
        let pending = try memory.timeline(filter: .pending).filter { $0.method == .model }
        XCTAssertEqual(Set(pending.map(\.predicate.rawValue)), ["has_owner", "works_with"])
        try memory.database.delete(MemoryEntry.self, id: saved[0].id)
        let remaining = try memory.timeline(filter: .pending).filter { $0.method == .model }
        XCTAssertEqual(remaining.map(\.predicate.rawValue), ["works_with"])
    }

    func testUnavailableParentCannotMakeScopedEvidenceUnassigned() throws {
        let (memory, profile, _, fact, _) = try workspace()
        let db = memory.database
        let project = Project(name: "Forest")
        var task = WorkItem(title: "Check correspondence")
        task.projectID = project.id
        var linked = Note(title: "Project account", body: "Mira mentioned Juniper on Friday.")
        linked.taskID = task.id
        try db.save(project)
        try db.save(task)
        try db.save(linked)
        let scoped = try XCTUnwrap(memory.timeline(project: project.id).first { $0.evidence.first?.source.id == linked.id })
        let proof = try XCTUnwrap(memory.extractionPassages(for: scoped, source: .init(linked)).passages.first)
        let request = try memory.previewExtraction(for: scoped, passages: [proof], profile: profile)
        for key in [MemorySourceKey(task), .init(project)] {
            var restricted = try MemoryPolicy.current(db)
            restricted.exclusions = [key]
            try memory.configure(restricted)
            XCTAssertThrowsError(try memory.validateExtractionPreview(request))
            XCTAssertTrue(try memory.extractionPassages(for: fact, source: .init(linked)).passages.isEmpty)
            XCTAssertTrue(try memory.extractionSources(for: fact, matching: "Project account").isEmpty)
            XCTAssertTrue(try memory.relatedExtractionPassages(for: fact).isEmpty)
        }
        for provider in [MemoryProvider.projects, .tasks] {
            var restricted = try MemoryPolicy.current(db)
            restricted.exclusions = []
            restricted.providers = Set(MemoryProvider.allCases)
            restricted.providers.remove(provider)
            try memory.configure(restricted)
            XCTAssertThrowsError(try memory.validateExtractionPreview(request))
            XCTAssertTrue(try memory.extractionPassages(for: fact, source: .init(linked)).passages.isEmpty)
            XCTAssertTrue(try memory.relatedExtractionPassages(for: fact).isEmpty)
        }
    }

    func testRestoringAnIdenticalBackupInvalidatesAPreview() async throws {
        // Closing the first connection before replacing this disposable
        // database simulates a relaunch after an offline backup restore.
        func prepared() throws -> (MemoryExtraction.Request, URL, URL) {
            let (memory, profile, _, fact, passage) = try workspace()
            let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
            let url = memory.database.url
            let backup = url.appendingPathExtension("backup")
            try memory.database.backup(to: backup)
            return (request, url, backup)
        }
        let (request, url, backup) = try prepared()
        let files = FileManager.default
        try files.moveItem(at: url, to: url.appendingPathExtension("original"))
        try files.moveItem(at: backup, to: url)
        let restored = try Database(url: url)
        let memory = MemoryService(database: restored)
        let transport = ExtractionTransport(answer: answer)
        let agent = AgentService(database: restored, secrets: ExtractionSecrets(), transport: transport)
        XCTAssertThrowsError(try memory.validateExtractionPreview(request))
        do { _ = try await agent.extractRelationships(request, approved: true); XCTFail("Reused a preview after restore") } catch {}
        let messages = await transport.messages
        XCTAssertTrue(messages.isEmpty)
        XCTAssertTrue(try restored.all(AgentRun.self).isEmpty)
        let fresh = try memory.previewExtraction(for: request.anchor, passages: request.passages, profile: request.profile)
        XCTAssertEqual(fresh.message, request.message)
    }

    func testGeminiClientCannotExpandADocumentReferenceInAPassage() throws {
        let (memory, _, _, fact, _) = try workspace()
        let source = Note(title: "Reference", body: "Juniper asks @private-file to look at Mira.")
        try memory.database.save(source)
        let excerpt = try XCTUnwrap(memory.extractionPassages(for: fact, source: .init(source)).passages.first)
        for model in AgentProvider.geminiCLI.suggestedModels {
            let profile = AgentProfile(provider: .geminiCLI, model: model)
            try memory.database.save(profile)
            let preview = try memory.previewExtraction(for: fact, passages: [excerpt], profile: profile)
            XCTAssertEqual(preview.destination, "gemini")
            XCTAssertFalse(preview.payload.contains("@"))
            XCTAssertTrue(preview.payload.contains(#"\u0040private-file"#))
            let args = try JSONDecoder().decode([String].self, from: Data(try XCTUnwrap(preview.arguments).utf8))
            XCTAssertEqual(Array(args.suffix(2)), ["--model", model])
            XCTAssertFalse(args.contains(where: { $0.contains("Juniper") }))
        }
    }

    func testForgettingMergedClaimSurvivesRemovingItsAlias() async throws {
        let (memory, profile, _, fact, passage) = try workspace()
        try memory.add(.init(subject: "Juniper", predicate: "uses", object: "Wood", category: .semantic))
        try memory.add(.init(subject: "Cedar", predicate: "uses", object: "Steel", category: .semantic))
        let before = try XCTUnwrap(memory.entities(named: "Juniper").first)
        let after = try XCTUnwrap(memory.entities(named: "Cedar").first)
        let alias = try memory.merge(before, into: after)
        let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        let agent = AgentService(database: memory.database, secrets: ExtractionSecrets(), transport: ExtractionTransport(answer: answer))
        let reply = try await agent.extractRelationships(request, approved: true)
        let proposed = try memory.reviewExtraction(reply)
        try memory.saveExtraction(proposed, keeping: [proposed.rows[0].id])
        let saved = try XCTUnwrap(memory.timeline(filter: .pending).first { $0.method == .model })
        XCTAssertEqual(saved.subject.id, after.id)
        try memory.review(saved, as: .forget)
        try memory.removeAlias(alias)
        XCTAssertTrue(try memory.timeline(filter: .pending).isEmpty)
        let replay = try memory.reviewExtraction(reply)
        XCTAssertTrue(replay.rows[0].duplicate)
        XCTAssertFalse(replay.rows[0].eligible)
        XCTAssertThrowsError(try memory.saveExtraction(replay, keeping: [replay.rows[0].id]))
    }

    func testExtractionNeverAddsBriefsOrOffersHandoffs() async throws {
        let (memory, profile, _, _, _) = try workspace()
        let db = memory.database
        let project = Project(name: "Private hidden project")
        var task = WorkItem(title: "Private hidden task")
        task.projectID = project.id
        task.notes = sentence
        try db.save(project)
        try db.save(task)
        var scope = try MemoryPolicy.current(db)
        scope.offerConsolidation = true
        scope.autoBrief = true
        try memory.configure(scope)
        try memory.add(MemoryEntry(subject: "Juniper", predicate: "requires", object: "HIDDEN PAPER", category: .semantic, projectID: project.id))
        let transport = ExtractionTransport(answer: answer)
        let agent = AgentService(database: db, secrets: ExtractionSecrets(), transport: transport)
        try agent.approveBriefings(XCTUnwrap(agent.memoryOptions(profileID: profile.id, taskID: task.id)))
        let fact = try XCTUnwrap(memory.timeline(project: project.id).first { $0.evidence.first?.quote == sentence })
        let passage = try XCTUnwrap(memory.extractionPassages(for: fact, source: .init(task), matching: "Juniper").passages.first)
        let request = try memory.previewExtraction(for: fact, passages: [passage], profile: profile)
        let reply = try await agent.extractRelationships(request, approved: true)
        let messages = await transport.messages
        XCTAssertEqual(messages, [request.message])
        XCTAssertFalse(messages[0].contains("HIDDEN PAPER"))
        XCTAssertFalse(messages[0].contains(project.name))
        XCTAssertFalse(messages[0].contains(task.title))
        XCTAssertNil(reply.run.memoryReceiptID)
        XCTAssertNil(reply.run.pendingMemory)
        XCTAssertNil(agent.memoryActions(for: reply.run))
        XCTAssertNil(try agent.handoffReview(reply.run.id))
        XCTAssertTrue(try memory.receipts().isEmpty)
    }
}
