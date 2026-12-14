import XCTest
@testable import DaymarkCore

private struct DraftNoSecrets: AgentSecrets {
    func read(_ profile: AgentProfile) throws -> String? { throw DaymarkError("Unexpected key lookup") }
    func set(_ key: String?, for profile: AgentProfile) throws { throw DaymarkError("Unexpected key save") }
}

private actor DraftTransport: AgentTransporting {
    var messages = [String]()
    var output = ""
    func setOutput(_ answer: String) { output = answer }
    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        messages.append(message)
        progress("One transient response line")
        return AgentResponse(text: output, model: "studio", usage: AgentUsage(inputTokens: 82, outputTokens: 30))
    }
}

final class PrivateDraftTests: XCTestCase {
    private let secret = ["Minseo", "₩840,000", "Jae", "Friday"]
    private let text = "Minseo needs the revised bid of ₩840,000 from Jae by Friday.\nPlease tell Minseo."
    private func service(with transport: DraftTransport) throws -> AgentService {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let db = try Database(url: dir.appendingPathComponent("fixture.sqlite"))
        return AgentService(database: db, secrets: DraftNoSecrets(), transport: transport)
    }

    private func fixture() throws -> PrivateDraft {
        var draft = try PrivateDraft(text)
        for value in secret.reversed() {
            try draft.protect((text as NSString).range(of: value), allMatches: true)
        }
        return draft
    }

    func testRoundTripLeavesHumanInChargeOfChangedMeanings() throws {
        let draft = try fixture()
        let exchange = try draft.preview(.courteous)
        XCTAssertEqual(draft.ranges.count, 5)
        XCTAssertEqual(Set(exchange.tokens).count, 5)
        for word in secret { XCTAssertFalse(exchange.message.contains(word)) }
        let rewrite = exchange.block.replacingOccurrences(of: " by ", with: " after ")
        let checked = try exchange.check(rewrite)
        XCTAssertEqual(checked.original.map(\.text).joined(), text)
        XCTAssertEqual(checked.restored, text.replacingOccurrences(of: " by ", with: " after "))
        XCTAssertEqual(checked.suggestion.compactMap(\.index), [0, 1, 2, 3, 4])
        for word in secret { XCTAssertFalse(checked.suggestion.map(\.placeholder).joined().contains(word)) }
        XCTAssertEqual(try exchange.check(exchange.block).restored, text)
        XCTAssertEqual(try exchange.check(exchange.block.replacingOccurrences(of: "\n", with: "\r\n")).restored, text)
    }

    func testChooseEachPassageWhileKeepingAllProtectedDetails() throws {
        let packet = try fixture().preview(.courteous)
        let reply = packet.block.replacingOccurrences(of: " by ", with: " after ")
            .replacingOccurrences(of: "Please tell", with: "Could you tell")
            .replacingOccurrences(of: "needs the", with: "requests the")
        let review = try packet.check(reply)
        XCTAssertEqual(review.changes.map(\.id), [1, 3, 4])
        XCTAssertEqual(review.combining(keepOriginal: []).map(\.text).joined(), review.restored)
        let selected = review.combining(keepOriginal: [1, 3])
        XCTAssertEqual(selected.map(\.text).joined(), text.replacingOccurrences(of: "Please tell", with: "Could you tell"))
        XCTAssertEqual(selected.compactMap(\.index), [0, 1, 2, 3, 4])
        XCTAssertEqual(review.combining(keepOriginal: [1, 3, 4]).map(\.text).joined(), text)
        XCTAssertEqual(try packet.check(packet.block).changes, [])
    }

    func testLiteralPerspectiveDoesNotLeakDuplicatesOrNormalization() throws {
        let line = "김민서 👩🏽‍💻 Cafe\u{301}\r\nCafé 김민서"
        var doc = try PrivateDraft(line)
        try doc.protect((doc.source as NSString).range(of: "김민서"))
        XCTAssertNotNil(doc.exposedRepeat)
        XCTAssertThrowsError(try doc.preview(.clear))
        try doc.protect(try XCTUnwrap(doc.exposedRepeat))
        try doc.protect((doc.source as NSString).range(of: "Café"), allMatches: true)
        XCTAssertEqual(doc.ranges.count, 4)
        XCTAssertNil(doc.exposedRepeat)
        let packet = try doc.preview(.clear)
        XCTAssertFalse(packet.message.contains("김민서"))
        XCTAssertFalse(packet.message.contains("Café"))
        XCTAssertEqual(Array(try packet.check(packet.block).restored.utf8), Array(doc.source.utf8))
        doc.remove(doc.ranges[0])
        XCTAssertNotNil(doc.exposedRepeat)
        XCTAssertThrowsError(try doc.preview(.clear))
    }

    func testSelectionRejectsOverlapSplitGlyphsAndInvalidOffsets() throws {
        var doc = try PrivateDraft("🐒 Jim\n👨‍👩‍👦‍👦")
        for invalid in [NSRange(location: 1, length: 1), NSRange(location: 0, length: 0),
                        NSRange(location: 0, length: .max), NSRange(location: -1, length: 1),
                        NSRange(location: NSNotFound, length: 1), NSRange(location: 5, length: 2),
                        NSRange(location: 2, length: 1), NSRange(location: 7, length: 2)] {
            XCTAssertThrowsError(try doc.protect(invalid))
        }
        try doc.protect(NSRange(location: 2, length: 4))
        XCTAssertEqual(doc.value(at: 0), "Jim")
        XCTAssertNil(doc.value(at: 1))
        XCTAssertThrowsError(try doc.protect(NSRange(location: 4, length: 2)))
        XCTAssertEqual(doc.ranges.count, 1)
    }

    func testReplyRejectsBrokenMarkersMixedWindowsAndMovedLines() throws {
        let draft = try fixture()
        let packet = try draft.preview(.proofread)
        let other = try draft.preview(.proofread)
        let tokens = packet.tokens
        let block = packet.block
        func replacing(_ old: String, _ new: String) -> String { block.replacingOccurrences(of: old, with: new) }
        let swap = replacing(tokens[0], "temporary").replacingOccurrences(of: tokens[2], with: tokens[0])
            .replacingOccurrences(of: "temporary", with: tokens[2])
        let moved = replacing(" by " + tokens[3] + ".\nPlease", ".\nBy " + tokens[3] + " please")
        let errors = [other.block, replacing(tokens[1], other.tokens[1]), replacing(tokens[1], ""),
                      replacing(tokens[2], tokens[2] + tokens[2]), replacing(tokens[0], "⟦broken⟧"),
                      replacing(tokens[1], "⟦" + tokens[1]), replacing(tokens[1], tokens[1] + "⟧"),
                      replacing(tokens[2], tokens[2] + String(tokens[2].dropFirst().dropLast())),
                      "Here you go\n" + block, block + "\nThanks!", block + "\n" + block,
                      replacing("needs", "needs\nanother line"), replacing("bid", "bi\u{202e}d"), swap, moved]
        for response in errors { XCTAssertThrowsError(try packet.check(response)) }
        XCTAssertEqual(draft.source, text)
        XCTAssertEqual(try packet.check(block).restored, text)
    }

    func testHighlightsRetainEveryCharacterAndSeparateChangedWords() throws {
        let source = "Can you confirm the date by Thursday?"
        let revision = "Could you confirm the date after Thursday?"
        let words = DraftWording(source, revision)
        XCTAssertEqual(words.before.filter(\.changed).map(\.text), ["Can", "by"])
        XCTAssertEqual(words.after.filter(\.changed).map(\.text), ["Could", "after"])
        let pairs = [("", "New"), ("Remove", ""), (source, revision),
                     ("김민서 님, 보낼까요?", "김민서 님, 보냈어요!"),
                     ("👩🏽‍💻  One.\n", "👩🏽‍💻 One?\n"),
                     (String(repeating: "old ", count: 600), String(repeating: "replace ", count: 600))]
        for (original, changed) in pairs {
            let spans = DraftWording(original, changed)
            XCTAssertEqual(Array(spans.before.map(\.text).joined().utf8), Array(original.utf8))
            XCTAssertEqual(Array(spans.after.map(\.text).joined().utf8), Array(changed.utf8))
        }
    }

    func testExtendedReplyWithManyLineBreaks() throws {
        let input = String(repeating: "\n", count: 11_990) + "A data"
        var draft = try PrivateDraft(input)
        try draft.protect((input as NSString).range(of: "data"))
        let exchange = try draft.preview(.proofread)
        XCTAssertEqual(try exchange.check(exchange.block).restored, input)
        XCTAssertThrowsError(try exchange.check(String(repeating: "X", count: 40_000)))
    }

    func testReservedTextBoundsAndEmptyMarks() throws {
        for invalid in ["", "  \n", "⟦USED-1⟧", "x⟧", "H\u{2067}i", "Oh\u{0000}", String(repeating: "z", count: 12_001)] {
            XCTAssertThrowsError(try PrivateDraft(invalid))
        }
        var doc = try PrivateDraft(String(repeating: "x ", count: 97))
        XCTAssertThrowsError(try doc.preview(.courteous))
        XCTAssertThrowsError(try doc.protect(NSRange(location: 0, length: 1), allMatches: true))
        XCTAssertTrue(doc.ranges.isEmpty)
    }

    func testHintsStayLocalAndRequireProtection() throws {
        var doc = try PrivateDraft("Contact river@example.org for ₩4,200 or 11/30 at https://example.org/people")
        let hints = doc.suggestions()
        XCTAssertEqual(hints.count, 4)
        XCTAssertEqual(hints.map { (doc.source as NSString).substring(with: $0) },
                       ["river@example.org", "₩4,200", "11/30", "https://example.org/people"])
        XCTAssertTrue(doc.ranges.isEmpty)
        for hint in hints { try doc.protect(hint) }
        XCTAssertEqual(doc.suggestions(), [])
        XCTAssertFalse(try doc.preview(.concise).message.contains("example.org"))
    }

    func testHintLookupKeepsMultilingualEmailAddressesTogether() throws {
        let input = String(repeating: "한", count: 11_800) + "\n김세종@example.org and mail+alias@example.co.uk"
        let document = try PrivateDraft(input)
        XCTAssertEqual(document.suggestions().map { (input as NSString).substring(with: $0) },
                       ["김세종@example.org", "mail+alias@example.co.uk"])
    }

    func testMaskedOnlyExactHTTPMessageStorageAndUsage() async throws {
        let fixtureWorker = DraftTransport()
        let agents = try service(with: fixtureWorker)
        let db = agents.database
        let profile = try agents.saveProfile(AgentProfile(provider: .omlx, model: "studio"))
        try db.save(Note(title: "Classified", body: "Source that is not attached"))
        try db.save(WorkItem(title: "Unrelated task"))
        let exchange = try fixture().preview(.courteous)
        let submission = try exchange.submission(to: profile)
        XCTAssertEqual(submission.endpoint.absoluteString, profile.endpoint + "/chat/completions")
        let request = try AgentTransport.request(profile: profile, key: nil, message: submission.message)
        let wire = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        let sent = try XCTUnwrap(wire["messages"] as? [[String: String]])
        XCTAssertEqual(sent, [["role": "user", "content": exchange.message]])
        let run = try agents.prepareDraft(submission)
        await fixtureWorker.setOutput(exchange.block)
        let final = try await agents.execute(run.id)
        let messages = await fixtureWorker.messages
        XCTAssertEqual(messages, [exchange.message])
        XCTAssertEqual(final.maskedDraft, true)
        XCTAssertEqual(final.status, .completed)
        XCTAssertEqual(final.role, .writer)
        XCTAssertEqual(final.prompt, exchange.message)
        XCTAssertEqual(final.output, exchange.block)
        XCTAssertEqual(final.usage.totalTokens, 112)
        XCTAssertEqual(final.summary, "Masked reply received")
        XCTAssertNil(final.parentRunID)
        XCTAssertNil(final.taskID)
        XCTAssertEqual(final.noteIDs, [])
        XCTAssertEqual(try exchange.check(final.output).restored, text)
        let fresh = try Database(url: db.url)
        let json = String(decoding: try Database.encoder().encode(fresh.all(AgentRun.self)), as: UTF8.self)
        for detail in secret + ["Classified", "Unrelated task", "One transient response line"] {
            XCTAssertFalse(json.contains(detail))
            XCTAssertFalse(exchange.message.contains(detail))
        }
    }

    func testDraftPreparationRejectsCLIChangedProfilesAndAddedContext() async throws {
        let worker = DraftTransport()
        let agents = try service(with: worker)
        let exchange = try fixture().preview(.proofread)
        for provider in AgentProvider.allCases where provider.isCLI || provider == .external {
            XCTAssertThrowsError(try exchange.submission(to: AgentProfile(provider: provider, model: "test")))
        }
        var profile = try agents.saveProfile(AgentProfile(provider: .llamaCpp, model: "studio"))
        let stale = try exchange.submission(to: profile)
        profile.model = "replacement"
        try agents.saveProfile(profile)
        XCTAssertThrowsError(try agents.prepareDraft(stale))
        XCTAssertEqual(try agents.database.all(AgentRun.self).count, 0)
        for index in 0...3 {
            var run = try agents.prepareDraft(exchange.submission(to: profile))
            switch index {
            case 0: run.parentRunID = UUID()
            case 1: run.prompt += "extra"
            case 2: run.noteIDs = [UUID()]
            default: profile.model = "swapped"; try agents.saveProfile(profile)
            }
            try agents.database.save(run)
            let refused = try await agents.execute(run.id)
            XCTAssertEqual(refused.status, .failed)
        }
        let messages = await worker.messages
        XCTAssertEqual(messages.count, 0)
    }
}
