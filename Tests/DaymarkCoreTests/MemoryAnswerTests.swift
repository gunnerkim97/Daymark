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

    private func decision(_ id: Int, verdict: String = "direct", coverage: String = "complete") -> String {
        #"{"coverage":"\#(coverage)","checks":[{"point":1,"verdict":"\#(verdict)","sources":[\#(id)]}]}"#
    }

    func testReviewHasIndependentConsentScopeAndRun() async throws {
        let (memory, author, note, sources) = try await workspace()
        let db = memory.database
        let source = sources[0]
        let checker = AgentProfile(name: "Second opinion", provider: .llamaCpp, model: "separate")
        try db.save(checker)
        let draftRequest = try memory.previewAnswer(question, sources: [source], project: nil, profile: author)
        let generator = ReviewedTestTransport(answer: #"{"points":[\#(row(source.id, sentence, sentence))]}"#)
        let service = AgentService(database: db, secrets: ReviewedTestSecrets(), transport: generator)
        let draft = try await service.answerFromMemory(draftRequest, approved: true)
        XCTAssertTrue(draft.needsReview && !draft.reviewed)
        XCTAssertEqual(draft.status, .incomplete)
        XCTAssertEqual(draft.points.first?.status, .incomplete)
        XCTAssertThrowsError(try MemoryService(database: db, access: .tools).previewAnswerReview(draft, profile: checker))
        let request = try memory.previewAnswerReview(draft, profile: checker)
        XCTAssertTrue(request.isReview)
        XCTAssertEqual(request.profile, checker)
        XCTAssertTrue(request.message.contains(sentence) && request.message.contains("proposals"))
        for excluded in [second, note.title, author.name, source.fact.id, "PRIVATE_EXTRA"] {
            XCTAssertFalse(request.payload.contains(excluded))
        }
        let reviewer = ReviewedTestTransport(answer: decision(source.id))
        let checking = AgentService(database: db, secrets: ReviewedTestSecrets(), transport: reviewer)
        do { _ = try await checking.answerFromMemory(request); XCTFail("No second approval") } catch {}
        XCTAssertEqual(try db.all(AgentRun.self).count, 1)
        let final = try await checking.answerFromMemory(request, approved: true)
        XCTAssertTrue(final.reviewed && !final.needsReview)
        XCTAssertEqual(final.status, .verified)
        XCTAssertEqual(final.points.first?.text, sentence)
        XCTAssertThrowsError(try memory.previewAnswerReview(final, profile: checker))
        do { _ = try await checking.answerFromMemory(request, approved: true); XCTFail("Review reused") } catch {}
        let sent = await reviewer.messages
        XCTAssertEqual(sent, [request.message])
        let runs = try db.all(AgentRun.self)
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs.compactMap(\.usage.totalTokens).reduce(0, +), 266)
        let history = String(decoding: try Database.encoder().encode(runs), as: UTF8.self)
        for excluded in ["Elena", "PRIVATE", "proposals", question, "verdict", "Soleil"] {
            XCTAssertFalse(history.contains(excluded))
        }
    }

    func testReviewRechecksOriginAndDraftDuringDispatch() async throws {
        for mode in 0...3 {
            let (memory, author, note, sources) = try await workspace()
            let db = memory.database
            let source = sources[0]
            let reviewer = AgentProfile(name: "Review", provider: .llamaCpp, model: "other")
            try db.save(reviewer)
            let first = try memory.previewAnswer(question, sources: [source], project: nil, profile: author)
            let model = ReviewedTestTransport(answer: #"{"points":[\#(row(source.id, sentence, sentence))]}"#)
            let draft = try await AgentService(database: db, secrets: ReviewedTestSecrets(), transport: model)
                .answerFromMemory(first, approved: true)
            let review = try memory.previewAnswerReview(draft, profile: reviewer)
            if mode == 0 { try db.save(author) }
            if mode == 1 { try db.delete(AgentRun.self, id: draft.run.id) }
            let transport = ReviewedTestTransport(answer: decision(source.id)) {
                if mode == 2 { try db.delete(Note.self, id: note.id) }
                if mode == 3 { try db.save(draft.run) }
            }
            let service = AgentService(database: db, secrets: ReviewedTestSecrets(), transport: transport)
            do { _ = try await service.answerFromMemory(review, approved: true); XCTFail("Stale review") } catch {}
            let sent = await transport.messages
            XCTAssertEqual(sent.count, mode < 2 ? 0 : 1)
            XCTAssertThrowsError(try memory.checkAnswerPreview(review))
            XCTAssertThrowsError(try memory.previewAnswerReview(draft, profile: reviewer))
        }
    }

    func testReviewChecksBothLanguagesAndWithholdsUnsupportedParts() async throws {
        let (memory, profile, _, sources) = try await workspace()
        let question = "Atlas 낭독회는 어디에서 몇 시에 시작하나요?"
        let focus = MemoryAnswer.Focus(question: question)
        XCTAssertTrue(focus.targets.contains("Place") && focus.targets.contains("Time"))
        XCTAssertTrue(focus.anchors.contains("Atlas"))
        let request = try memory.previewAnswer(question, sources: sources, project: nil, profile: profile)
        let a = sources[0].id, b = sources[1].id
        let raw = #"{"points":[\#(row(a, sentence, "장소는 Café Soleil입니다.")),\#(row(b, second, second))]}"#
        let draft = try MemoryAnswer.assess(raw, request: request, draft: nil)
        XCTAssertEqual(draft.points.count, 2)
        let partial = #"{"coverage":"partial","checks":[{"point":2,"verdict":"direct","sources":[\#(b)]},{"point":1,"verdict":"partial","sources":[\#(a)]}]}"#
        let subset = try MemoryAnswer.assess(partial, request: request, draft: draft)
        XCTAssertEqual(subset.status, .incomplete)
        XCTAssertEqual(subset.points.map(\.text), [second])
        XCTAssertEqual(subset.discarded, 1)
        let single = try memory.previewAnswer("낭독회는 몇 시에 시작하나요?", sources: sources, project: nil, profile: profile)
        let one = try MemoryAnswer.assess(#"{"points":[\#(row(b, second, second))]}"#, request: single, draft: nil)
        for (verdict, coverage, status) in [
            ("inferred", "complete", MemoryAnswer.Status.inferred), ("disputed", "disputed", .disputed),
            ("direct", "partial", .incomplete), ("unsupported", "complete", .unknown),
            ("direct", "none", .unknown), ("partial", "partial", .unknown)
        ] {
            let final = try MemoryAnswer.assess(decision(b, verdict: verdict, coverage: coverage), request: single, draft: one)
            XCTAssertEqual(final.status, status)
            XCTAssertEqual(final.points.isEmpty, status == .unknown)
        }
        let disputed = try MemoryAnswer.assess(decision(b, verdict: "unsupported", coverage: "disputed"),
                                               request: single, draft: one)
        XCTAssertTrue(disputed.points.isEmpty)
        XCTAssertEqual(disputed.status, .disputed)
        XCTAssertTrue(disputed.reasons.contains("Conflicting accounts"))
        for bad in [decision(a), decision(b, verdict: "certain"), decision(b, coverage: "certain"),
                    decision(b).replacingOccurrences(of: "\"point\"", with: "\"text\":\"new answer\",\"point\""),
                    partial, "{}", #"{"coverage":"none","checks":[]}"#] {
            XCTAssertThrowsError(try MemoryAnswer.assess(bad, request: request, draft: one))
        }
        XCTAssertThrowsError(try MemoryAnswer.assess(decision(a), request: request, draft: draft))
        XCTAssertThrowsError(try MemoryAnswer.assess(partial.replacingOccurrences(of: "point\":2", with: "point\":1"),
                                                     request: request, draft: draft))
    }

    func testReviewCannotPromoteWrongValueOrTamperedText() async throws {
        let (memory, profile, _, sources) = try await workspace()
        let request = try memory.previewAnswer(question, sources: sources, project: nil, profile: profile)
        let id = sources[0].id
        let wrong = row(id, sentence, "The reading is at 17:00 on Friday.")
        let valid = row(id, sentence, "Café Soleil")
        let raw = #"{"points":[\#(wrong),\#(valid)]}"#
        let draft = try MemoryAnswer.assess(raw, request: request, draft: nil)
        XCTAssertEqual(draft.points.map(\.text), ["Café Soleil"])
        XCTAssertEqual(draft.points.first?.id, 1)
        let preview = try MemoryAnswer.prompt(question: question, sources: sources, draft: draft)
        XCTAssertFalse(preview.contains("17:00"))
        let final = try MemoryAnswer.assess(decision(id), request: request, draft: draft)
        XCTAssertEqual(final.status, .incomplete)
        XCTAssertEqual(final.discarded, 1)
        let empty = try MemoryAnswer.assess(#"{"points":[\#(wrong)]}"#, request: request, draft: nil)
        XCTAssertEqual(empty.status, .unknown)
        XCTAssertTrue(empty.points.isEmpty)
        XCTAssertThrowsError(try MemoryAnswer.assess(decision(id), request: request, draft: empty))
    }

    func testQuestionsAndRefusalsAreNotClaims() async throws {
        let (memory, profile, _, sources) = try await workspace()
        let cases = [
            (question, "Where is the other reading?"),
            (question, "Where will the reading take place."),
            (question, "The text does not specify a venue."),
            ("Atlas 낭독회 장소는 어디인가요?", "다른 낭독회는 어디에서 열리나요？"),
            ("누가 낭독하나요?", "본문에서 알 수 없습니다.")
        ]
        for (input, words) in cases {
            let request = try memory.previewAnswer(input, sources: sources, project: nil, profile: profile)
            let raw = #"{"points":[\#(row(sources[0].id, sentence, words))]}"#
            let result = try MemoryAnswer.assess(raw, request: request, draft: nil)
            XCTAssertEqual(result.status, .unknown)
            XCTAssertEqual(result.reasons, ["No conclusion"])
            XCTAssertTrue(result.points.isEmpty)
        }
    }

    func testIndependentComparisonAndPartialCoverage() async throws {
        let (memory, profile, _, sources) = try await workspace()
        func comparison(_ question: String, _ left: String, _ right: String) -> MemoryAnswer.CoverageCheck {
            let pair = zip(sources, [left, right]).map { value, excerpt in
                MemoryAnswer.Source(id: value.id, fact: value.fact, proof: value.proof, excerpt: excerpt,
                                    conflicting: false, receiptID: value.receiptID, digest: value.digest)
            }
            return MemoryAnswer.CoverageCheck(question: question, sources: pair)
        }
        for input in ["What time does the venue open?", "Where is the time capsule?", "장소 예약 시간은 언제인가요?", "Can I bring the same pass tomorrow?"] {
            let check = MemoryAnswer.CoverageCheck(question: input, sources: sources)
            XCTAssertFalse(check.multiple || check.comparison, input)
        }
        let q = "Do the accounts agree on the number of guests?"
        XCTAssertTrue(comparison(q, "One report lists 68 guests.", "The other report lists 67 guests.").conflicting)
        XCTAssertTrue(comparison("두 공지가 같은 말을 하나요?", "첫 공지에는 주차가 허용된다.", "다른 공지에는 주차가 금지된다.").conflicting)
        XCTAssertFalse(comparison(q, "One report lists 18 guests.", "The other report lists 18 guests.").conflicting)
        XCTAssertFalse(comparison(q, "One report lists 18 guests.", "Another report lists 16 helpers.").conflicting)
        XCTAssertTrue(comparison("Can we confirm the total number of history books in this donation?",
                                 "The librarian recorded a donation of 30 history books.",
                                 "The intake form says the donation was 28 history books.").conflicting)
        XCTAssertFalse(comparison("Can we confirm the total number of history books in this donation?",
                                  "The librarian recorded a donation of 30 history books.",
                                  "The intake form says the donation was 28 history maps.").conflicting)
        XCTAssertTrue(comparison("금요일에 미술관을 방문할 수 있다고 확정해도 되나요?",
                                 "금요일에는 미술관이 개방됩니다.", "미술관은 금요일에 폐쇄된다는 공지입니다.").conflicting)
        XCTAssertFalse(comparison("What is the new count?", "It was 19 last week.", "It is 17 now.").conflicting)
        for question in ["Where is the reading and who is the host?", "낭독회 장소와 진행자 이름은 무엇인가요?"] {
            let request = try memory.previewAnswer(question, sources: sources, project: nil, profile: profile)
            let id = sources[0].id
            let raw = #"{"points":[\#(row(id, sentence, "Café Soleil"))]}"#
            let draft = try MemoryAnswer.assess(raw, request: request, draft: nil)
            let reviewed = try MemoryAnswer.assess(decision(id), request: request, draft: draft)
            XCTAssertEqual(reviewed.status, .incomplete)
            XCTAssertEqual(reviewed.points.count, 1)
        }
    }

    func testOnlyOneUnambiguousDuplicateCloserCanBeRemoved() async throws {
        let (memory, profile, _, sources) = try await workspace()
        let request = try memory.previewAnswer(question, sources: sources, project: nil, profile: profile)
        let id = sources[0].id
        let json = #"{"points":[\#(row(id, sentence, sentence))]}"#
        let double = json.replacingOccurrences(of: "}]", with: "}}]", options: [], range: json.range(of: "}]"))
        let parsed = try MemoryAnswer.assess(double, request: request, draft: nil)
        XCTAssertEqual(parsed.points.map(\.text), [sentence])
        XCTAssertEqual(parsed.reasons, ["Duplicate bracket removed"])
        for bad in [String(json.dropLast()), json + "}", "Preface " + json, json + json,
                    json.replacingOccurrences(of: "}]", with: "}}]"),
                    json.replacingOccurrences(of: "\"source\":", with: "\"source\":800,\"source\":")] {
            XCTAssertThrowsError(try MemoryAnswer.assess(bad, request: request, draft: nil))
        }
        let duplicated = decision(id).replacingOccurrences(of: "\"verdict\":", with: "\"verdict\":\"unsupported\",\"verdict\":")
        XCTAssertThrowsError(try MemoryAnswer.assess(duplicated, request: request, draft: parsed))
        let fenced = String(repeating: "\u{60}", count: 3)
        let read = try MemoryAnswer.assess(fenced + "json\n" + json + "\n" + fenced, request: request, draft: nil)
        XCTAssertEqual(read.points.map(\.text), [sentence])
    }

    func testBalancedTitleAndDashRecoveryUsesOriginalCharacters() {
        let text = "🌿 지은이는 ‘초록 숲’이라고 썼다. ‘강’은 지웠다."
        XCTAssertEqual(MemoryAnswer.recoverTypography("지은이는 '초록 숲'이라고 썼다. '강'은 지웠다.", in: text),
                       String(text.dropFirst(2)))
        let walk = "Plan — it’s a morning walk."
        XCTAssertEqual(MemoryAnswer.recoverTypography("Plan -- it's a morning walk.", in: "Before — start. " + walk), walk)
        XCTAssertEqual(MemoryAnswer.recoverTypography(#"A "Red door" sign."#, in: "A “Red door” sign."), "A “Red door” sign.")
        for bad in ["'초록 숲", "초록 숲'이라고", "'초록숲'", "'초록 숲'.", "‘초록 숲'", "’초록 숲‘"] {
            XCTAssertNil(MemoryAnswer.recoverTypography(bad, in: text))
        }
        XCTAssertNil(MemoryAnswer.recoverTypography("'정원'", in: "이름 ‘정원’ 혹은 ‘정원’"))
        XCTAssertNil(MemoryAnswer.recoverTypography("‘21' cm", in: "‘21’ cm"))
        XCTAssertNil(MemoryAnswer.recoverTypography("AB--CD", in: "AB—CD"))
        XCTAssertNil(MemoryAnswer.recoverTypography("8 -- 4", in: "8 − 4"))
        XCTAssertNil(MemoryAnswer.recoverTypography("Plan -- it's a morning walk.", in: "Plan — it’s an evening walk."))
    }

    func testRecoverOnlyUniqueWordApostrophesAndKeepOriginalBytes() async throws {
        let exact = "Today’s venue is O’Brien’s Café."
        let typed = "Today's venue is O'Brien's Café."
        let excerpt = "🌙 오늘. " + exact
        XCTAssertEqual(MemoryAnswer.recoverApostrophe(typed, in: excerpt), exact)
        XCTAssertEqual(MemoryAnswer.recoverApostrophe(exact, in: typed), typed)
        XCTAssertNil(MemoryAnswer.recoverApostrophe("door 'A'", in: "door ’A’"))
        XCTAssertNil(MemoryAnswer.recoverApostrophe("예'라고", in: "그는 ‘예’라고 말했다."))
        XCTAssertNil(MemoryAnswer.recoverApostrophe("book'shelf", in: "‘book’shelf"))
        XCTAssertEqual(MemoryAnswer.recoverApostrophe("Cafe\u{301}'s", in: "Cafe\u{301}’s"), "Cafe\u{301}’s")
        XCTAssertNil(MemoryAnswer.recoverApostrophe("8'2", in: "8’2"))
        XCTAssertNil(MemoryAnswer.recoverApostrophe(typed, in: exact + " " + exact))
        XCTAssertNil(MemoryAnswer.recoverApostrophe(typed, in: exact.replacingOccurrences(of: "é", with: "e\u{301}")))
        XCTAssertNil(MemoryAnswer.recoverApostrophe("Today's order is 29.", in: "Today’s order is 28."))
        let (memory, profile, _, _) = try await workspace()
        try memory.database.save(Note(title: "Venue", body: exact))
        let result = try await memory.retrieve(.init("venue"))
        let value = try XCTUnwrap(MemoryAnswer.sources(in: result).first { $0.excerpt == exact })
        let request = try memory.previewAnswer("What is the venue?", sources: [value], project: nil, profile: profile)
        let raw = #"{"points":[\#(row(value.id, typed, "O’Brien’s Café"))]}"#
        XCTAssertEqual(try MemoryAnswer.decode(raw, request: request).discarded, 1)
        let draft = try MemoryAnswer.assess(raw, request: request, draft: nil)
        let original = try XCTUnwrap(draft.points.first?.citations.first?.quote)
        XCTAssertTrue(original.utf8.elementsEqual(exact.utf8))
        let message = try MemoryAnswer.prompt(question: request.question, sources: request.sources, draft: draft)
        XCTAssertTrue(message.contains(exact) && !message.contains(typed))
        XCTAssertEqual(draft.reasons, ["Original apostrophe restored"])
    }
}
