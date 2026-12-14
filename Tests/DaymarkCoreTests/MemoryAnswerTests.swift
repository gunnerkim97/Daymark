import XCTest
@testable import DaymarkCore

final class MemoryAnswerTests: XCTestCase {
    let sentence = "Elena moved the Atlas reading to Café Soleil on Friday."
    let second = "Atlas 낭독회는 오후 세 시에 시작합니다."
    let question = "Where will the reading take place?"

    private func workspace() async throws -> (MemoryService, AgentProfile, Note, [MemoryAnswer.Source]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let database = try Database(url: root.appendingPathComponent("Questions.sqlite"))
        let memory = MemoryService(database: database)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.allowTools = true
        policy.autoBrief = true
        policy.providers = Set(MemoryProvider.allCases)
        policy.embedding = .init(provider: .off)
        try memory.configure(policy)
        let profile = AgentProfile(name: "Local reader", provider: .llamaCpp, model: "sample")
        let note = Note(title: "PRIVATE_TITLE", body: sentence + "\n" + second + "\nPRIVATE_EXTRA @not-a-file")
        try database.save(profile)
        try database.save(note)
        let briefing = try await memory.retrieve(.init("Atlas"))
        let values = MemoryAnswer.sources(in: briefing)
        let a = try XCTUnwrap(values.first { $0.excerpt == sentence })
        let b = try XCTUnwrap(values.first { $0.excerpt == second })
        return (memory, profile, note, [a,b])
    }

    private func row(_ id: Int, _ quote: String, _ text: String = "The venue is Café Soleil.") -> String {
        #"{"text":"\#(text)","citations":[{"source":\#(id),"quote":"\#(quote)"}]}"#
    }

    func testExplicitSelectionOneUseAndNoTranscript() async throws {
        let (memory, profile, note, sources) = try await workspace()
        let db = memory.database
        let request = try memory.previewAnswer(question, sources: [sources[0]], project: nil, profile: profile)
        XCTAssertEqual(request.destination, "http://127.0.0.1:8080/v1/chat/completions")
        XCTAssertTrue(request.message.contains(sentence))
        for secret in [second, note.title, note.id.uuidString, "PRIVATE_EXTRA", sources[0].fact.id] {
            XCTAssertFalse(request.payload.contains(secret))
        }
        let transport = ReviewedTestTransport(answer: #"{"points":[\#(row(sources[0].id, "Café Soleil"))]}"#)
        let service = AgentService(database: db, secrets: ReviewedTestSecrets(), transport: transport)
        do { _ = try await service.answerFromMemory(request); XCTFail("Consent required") } catch {}
        XCTAssertTrue(try db.all(AgentRun.self).isEmpty)
        let reply = try await service.answerFromMemory(request, approved: true)
        XCTAssertEqual(reply.points.first?.citations.first?.quote, "Café Soleil")
        XCTAssertEqual(reply.points.first?.citations.first?.source.fact.id, sources[0].fact.id)
        XCTAssertEqual(reply.run.usage.totalTokens, 133)
        XCTAssertTrue(reply.run.memoryAnswer == true)
        XCTAssertNil(service.memoryActions(for: reply.run))
        XCTAssertNil(reply.run.memoryReceiptID)
        XCTAssertTrue(reply.run.prompt.isEmpty && reply.run.output.isEmpty)
        do { _ = try await service.answerFromMemory(request, approved: true); XCTFail("Preview reused") } catch {}
        let received = await transport.messages
        XCTAssertEqual(received, [request.message])
        let recorded = String(decoding: try Database.encoder().encode(db.all(AgentRun.self)), as: UTF8.self)
        for privateText in [question, "Soleil", "PRIVATE", "Elena", "The venue", "Atlas"] {
            XCTAssertFalse(recorded.contains(privateText))
        }
        XCTAssertTrue(try db.all(MemoryEntry.self).isEmpty)
    }

    func testRejectInventedOrPartialChainsAndNonliteralSpelling() async throws {
        let (memory, profile, _, sources) = try await workspace()
        let request = try memory.previewAnswer(question, sources: sources, project: nil, profile: profile)
        let first = sources[0].id
        let last = sources[1].id
        let accepted = row(first, "Café Soleil")
        let chain = #"{"text":"A joint answer","citations":[{"source":\#(first),"quote":"Café"},{"source":\#(last),"quote":"오후 세 시"}]}"#
        let invalid = [row(first, "Cafe\u{301} Soleil"), row(last, "Café"), row(800, sentence),
                       chain.replacingOccurrences(of: "오후 세 시", with: "오후 네 시"), accepted,
                       row(first, ".", "Tiny"), row(first, "Atlas", "do\u{202E}it"), row(last, "Atlas", "password: example")]
        let raw = #"{"points":[\#(accepted),\#(chain)]}"#
        let verified = try MemoryAnswer.decode(raw, request: request)
        XCTAssertEqual(verified.points.map(\.citations.count), [1, 2])
        for item in invalid {
            let reply = try MemoryAnswer.decode(#"{"points":[\#(accepted),\#(item)]}"#, request: request)
            XCTAssertEqual(reply.discarded, 1)
            XCTAssertEqual(reply.points.count, 1)
        }
        for bad in ["{}", "done", #"{"points":[],"command":"delete"}"#, String(repeating: "a", count: 65_537)] {
            XCTAssertThrowsError(try MemoryAnswer.decode(bad, request: request))
        }
        XCTAssertTrue(try MemoryAnswer.decode(#"{"points":[]}"#, request: request).points.isEmpty)
    }

    func testReceiptScopeAndQuestionBoundaries() async throws {
        let (memory, profile, _, sources) = try await workspace()
        let tools = MemoryService(database: memory.database, access: .tools)
        XCTAssertThrowsError(try tools.previewAnswer(question, sources: sources, project: nil, profile: profile))
        XCTAssertThrowsError(try memory.previewAnswer(question, sources: sources, project: UUID(), profile: profile))
        XCTAssertThrowsError(try memory.previewAnswer(question, sources: [], project: nil, profile: profile))
        XCTAssertThrowsError(try memory.previewAnswer(question, sources: sources + sources, project: nil, profile: profile))
        for bad in [" ", "token\npassword=secret", "a\u{2066}b", String(repeating: "x", count: 1_201)] {
            XCTAssertThrowsError(try memory.previewAnswer(bad, sources: sources, project: nil, profile: profile))
        }
        let plain = try memory.previewAnswer("@file what changed?", sources: sources, project: nil, profile: profile)
        XCTAssertFalse(plain.message.contains("@file"))
        let extra = try await memory.retrieve(.init("Atlas"))
        let other = try XCTUnwrap(MemoryAnswer.sources(in: extra).first { $0.excerpt == second })
        XCTAssertThrowsError(try memory.previewAnswer(question, sources: [sources[0],other], project: nil, profile: profile))
    }

    func testChangeAfterPreviewAndDuringKeyLookup() async throws {
        let (memory, _, note, sources) = try await workspace()
        let db = memory.database
        var profile = AgentProfile(provider: .openAI, model: "sample")
        profile.hasKey = true
        try db.save(profile)
        let transport = ReviewedTestTransport(answer: #"{"points":[]}"#)
        let secrets = ReviewedTestSecrets {
            let other = try Database(url: db.url)
            try other.delete(Note.self, id: note.id)
        }
        let service = AgentService(database: db, secrets: secrets, transport: transport)
        let old = try memory.previewAnswer(question, sources: sources, project: nil, profile: profile)
        try db.save(profile)
        do { _ = try await service.answerFromMemory(old, approved: true); XCTFail("Profile has changed") } catch {}
        XCTAssertTrue(try db.all(AgentRun.self).isEmpty)
        let fresh = try memory.previewAnswer(question, sources: sources, project: nil, profile: profile)
        do { _ = try await service.answerFromMemory(fresh, approved: true); XCTFail("Deleted while reading key") } catch {}
        let messages = await transport.messages
        XCTAssertTrue(messages.isEmpty)
        XCTAssertEqual(try db.all(AgentRun.self).first?.status, .failed)
        XCTAssertThrowsError(try memory.checkAnswerPreview(fresh))
        XCTAssertThrowsError(try memory.checkAnswerSources(sources, project: nil))
    }

    func testReplyRevocationCancellationAndRedactedErrors() async throws {
        for mode in 0...2 {
            let (memory, profile, _, sources) = try await workspace()
            let db = memory.database
            let request = try memory.previewAnswer(question, sources: sources, project: nil, profile: profile)
            let transport = ReviewedTestTransport(answer: #"{"points":[]}"#) {
                if mode == 0 { try db.save(ReviewedTestSwitches(disabled: ["memory"])) }
                if mode == 1 { throw DaymarkError("PRIVATE echoed secret") }
                if mode == 2 {
                    let id = try XCTUnwrap(db.all(AgentRun.self).first?.id)
                    _ = try AgentService(database: db).cancel(id)
                }
            }
            let service = AgentService(database: db, secrets: ReviewedTestSecrets(), transport: transport)
            do { _ = try await service.answerFromMemory(request, approved: true); XCTFail("Access revoked or cancelled") }
            catch { XCTAssertFalse(error.localizedDescription.contains("PRIVATE")) }
            let run = try XCTUnwrap(db.all(AgentRun.self).first)
            XCTAssertEqual(run.status, mode == 2 ? .cancelled : .failed)
            let encoded = String(decoding: try Database.encoder().encode(run), as: UTF8.self)
            XCTAssertFalse(encoded.contains("PRIVATE"))
            if mode == 0 { XCTAssertEqual(run.usage.totalTokens, 133) }
        }
    }
}
