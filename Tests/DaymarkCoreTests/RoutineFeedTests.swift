import XCTest
@testable import DaymarkCore

private actor SampleFeedSource {
    var replies: [String: String] = [:]
    var requests: [URLRequest] = []
    func respond(_ host: String, _ body: String?) { replies[host] = body }
    func read(_ request: URLRequest) throws -> Data {
        requests.append(request)
        guard let host = request.url?.host, let text = replies[host] else { throw DaymarkError("Offline") }
        return Data(text.utf8)
    }
}

final class RoutineFeedTests: XCTestCase {
    private let first = "https://a.example.org/feed"
    private let second = "https://b.example.org/articles"
    private let third = "https://c.example.org/new"
    private func db() throws -> Database {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return try Database(url: root.appendingPathComponent("digest.sqlite"))
    }
    private func feed(_ sources: [String], stars: Bool = false) -> Routine {
        var routine = Routine(title: "Reading", action: stars ? .githubStars : .feed, schedule: .daily(minute: 510))
        routine.sources = sources
        return routine
    }
    private func body(_ entries: [(String, String, String)]) -> String {
        let rows = entries.map { id, name, link in
            "<item><guid>\(id)</guid><title>\(name)</title><link>\(link)</link></item>"
        }
        return "<rss><channel>\(rows.joined())</channel></rss>"
    }

    func testPreviewMatchesRulesLocallyAndDoesNotClaimOrRemember() async throws {
        let storage = try db()
        let host = SampleFeedSource()
        await host.respond("a.example.org", body([("1", "서울 Planning", "/1"), ("2", "Sponsored update", "/2")]))
        await host.respond("b.example.org", body([("1", "Café news", "/a")]))
        let service = RoutineService(database: storage, fetch: { try await host.read($0) })
        var draft = feed([first, second])
        draft.filters.include = ["서울", "CAFE"]
        draft.filters.exclude = ["sponsored"]
        let sample = try await service.readFeeds(draft)
        let result = try sample.preview()
        XCTAssertEqual(result.kept.map(\.article.title), ["서울 Planning", "Café news"])
        XCTAssertEqual(result.reports.map(\.kept), [1, 1])
        XCTAssertEqual(result.items.last?.decision, .excluded)
        XCTAssertEqual(result.items.last?.phrase, "sponsored")
        XCTAssertEqual(try sample.preview(using: .init(include: ["서울", "planning"], matchAll: true)).kept.count, 1)
        XCTAssertEqual(try sample.preview(using: .init(include: ["없음"])).kept.count, 0)
        let requests = await host.requests
        XCTAssertEqual(requests.compactMap { $0.url?.absoluteString }, [first, second])
        XCTAssertTrue(try storage.all(Routine.self).isEmpty)
        XCTAssertTrue(try storage.all(RoutineRun.self).isEmpty)
        XCTAssertTrue(try storage.all(Note.self).isEmpty)
        let job = try service.save(draft)
        let saved = try await service.run(job.id)
        let prior = try await service.readFeeds(job)
        let updated = try XCTUnwrap(storage.get(Routine.self, id: job.id))
        XCTAssertTrue(sample.predates(updated))
        XCTAssertFalse(prior.predates(updated))
        XCTAssertEqual(try prior.preview().reports.map(\.matchedBefore), [1, 1])
        XCTAssertEqual(saved.entryCount, 2)
        XCTAssertEqual(try storage.all(RoutineRun.self).count, 1)
        XCTAssertEqual(try storage.all(Note.self).count, 1)
    }

    func testGitHubLanguageTopicRepositoryIdentityAndPortableMetadata() throws {
        let a = #"[{"id":1,"full_name":"author/code","html_url":"https://github.com/author/code","language":"Swift","topics":["offline-first","editor"]},{"id":2,"full_name":"author/no","html_url":"https://github.com/author/no","language":null,"description":"editor"}]"#
        let b = #"[{"id":1,"full_name":"author/renamed","html_url":"https://github.com/author/renamed","language":"Swift","topics":["editor"]},{"id":3,"full_name":"org/demo","html_url":"https://github.com/org/demo","language":"Rust","description":"offline editor"}]"#
        var job = feed(["kim", "paper"], stars: true)
        job.filters = .init(include: ["editor"], languages: ["swift", "RUST"])
        let sample = try RoutineFeedBatch.sample(job, bodies: [Data(a.utf8), Data(b.utf8)])
        let result = try sample.preview()
        XCTAssertEqual(result.kept.map(\.article.title), ["author/code", "org/demo"])
        XCTAssertEqual(result.items.map(\.decision), [.keep, .duplicate, .otherLanguage, .keep])
        XCTAssertEqual(result.reports.map(\.duplicates), [0, 1])
        let note = try XCTUnwrap(RoutineDigest.feed(job, preview: result, at: Date()).note)
        XCTAssertNil(note.sourceURL)
        XCTAssertTrue(note.body.contains("Swift"))
        XCTAssertTrue(note.body.contains("@paper"))
        XCTAssertNotNil(note.displayDigest)
        let roundtrip = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(note))
        XCTAssertEqual(roundtrip.displayDigest, note.displayDigest)
        let codeOnly = try sample.preview(using: .init(languages: ["C"]))
        XCTAssertTrue(codeOnly.kept.isEmpty)
    }

    func testInterleavingIsFairAndFirstRunOverflowIsNotReplayed() async throws {
        let storage = try db()
        let host = SampleFeedSource()
        let refs = (0..<31).map { String($0) }
        for letter in ["a", "b"] {
            await host.respond("\(letter).example.org", body(refs.map { ($0, letter + $0, "/" + $0) }))
        }
        let service = RoutineService(database: storage, fetch: { try await host.read($0) })
        let job = try service.save(feed([first, second]))
        let result = try await service.run(job.id)
        XCTAssertEqual(result.entryCount, 20)
        XCTAssertEqual(result.sourceReports?.map(\.kept), [10, 10])
        XCTAssertEqual(result.sourceReports?.map(\.beyondLimit), [21, 21])
        let next = try await service.run(job.id)
        XCTAssertEqual(next.entryCount, 0)
        XCTAssertNil(next.noteID)
        var changed = try XCTUnwrap(storage.get(Routine.self, id: job.id))
        changed.filters.maximum = 3
        changed.sources.reverse()
        _ = try service.save(changed)
        let more = (0..<31).map { ("N\($0)", "New \($0)", "/\(100 + $0)") }
        await host.respond("b.example.org", body(more))
        let third = try await service.run(job.id)
        XCTAssertEqual(third.entryCount, 3)
        XCTAssertEqual(third.sourceReports?.map(\.matchedBefore), [0, 31])
        XCTAssertEqual(third.sourceReports?.map(\.beyondLimit), [28, 0])
    }

    func testPartialFailureRetainsGoodResultsAndRecoveryOnlyAddsNewItems() async throws {
        let storage = try db()
        let host = SampleFeedSource()
        let service = RoutineService(database: storage, fetch: { try await host.read($0) })
        await host.respond("a.example.org", body([("one", "First", "https://story.example.org/x?utm_source=a")]))
        let job = try service.save(feed([first, second]))
        let partial = try await service.run(job.id)
        XCTAssertEqual(partial.status, .partial)
        XCTAssertTrue(partial.status.needsAttention)
        XCTAssertEqual(partial.entryCount, 1)
        XCTAssertEqual(partial.sourceReports?.last?.issue, "Offline")
        XCTAssertNotNil(partial.noteID)
        await host.respond("b.example.org", body([("one", "Same link", "https://STORY.example.org/x?fbclid=b#section"),
                                                  ("two", "Second", "https://story.example.org/x?id=2")]))
        let recovered = try await service.run(job.id)
        XCTAssertEqual(recovered.status, .succeeded)
        XCTAssertEqual(recovered.entryCount, 1)
        let secondNote = try XCTUnwrap(storage.get(Note.self, id: XCTUnwrap(recovered.noteID)))
        XCTAssertTrue(secondNote.body.contains("Second"))
        XCTAssertFalse(secondNote.body.contains("Same link"))
        await host.respond("a.example.org", nil)
        await host.respond("b.example.org", nil)
        let offline = try await service.run(job.id)
        XCTAssertEqual(offline.status, .failed)
        XCTAssertNil(offline.noteID)
        XCTAssertEqual(try storage.all(Note.self).count, 2)
    }

    func testRuleChangesRecoverFilteredItemsWithoutDuplicatingSavedWork() async throws {
        let storage = try db()
        let host = SampleFeedSource()
        await host.respond("a.example.org", body([("1", "Story", "/one"), ("2", "Forecast", "/two")]))
        await host.respond("c.example.org", body([("1", "Unrelated", "/three")]))
        var task = feed([first])
        task.filters.exclude = ["FORECAST"]
        let service = RoutineService(database: storage, fetch: { try await host.read($0) })
        let saved = try service.save(task)
        let run = try await service.run(task.id)
        XCTAssertEqual(run.entryCount, 1)
        var renamed = saved
        renamed.title = "Daily headlines"
        let merged = try service.save(renamed, replacing: saved)
        XCTAssertEqual(merged.latestRunID, run.id)
        XCTAssertEqual(merged.knownEntries.count, 1)
        XCTAssertThrowsError(try service.save(saved, replacing: saved))
        let old = try XCTUnwrap(storage.get(Routine.self, id: task.id))
        var edited = old
        edited.filters = RoutineFeedRule()
        edited.sources = [third, first]
        _ = try service.save(edited, replacing: old)
        let next = try await service.run(task.id)
        XCTAssertEqual(next.sourceReports?.map(\.kept), [1, 1])
        let value = try XCTUnwrap(storage.get(Note.self, id: XCTUnwrap(next.noteID)))
        XCTAssertTrue(value.body.contains("Forecast"))
        XCTAssertFalse(value.body.contains("Story"))
        try service.delete(task.id)
        XCTAssertThrowsError(try service.save(edited, replacing: old))
    }

    func testInvalidSourcesAndRulesFailBeforeAnyFetch() async throws {
        let storage = try db()
        let host = SampleFeedSource()
        let service = RoutineService(database: storage, fetch: { try await host.read($0) })
        let invalid = feed([first, "https://example.org/rss?api_key=secret"])
        do {
            _ = try await service.readFeeds(invalid)
            XCTFail("The token-bearing source must be rejected")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Source 2")) }
        let requests = await host.requests
        XCTAssertEqual(requests.count, 0)
        XCTAssertThrowsError(try service.save(feed([first, first])))
        XCTAssertThrowsError(try service.save(feed(["Kim", "kim"], stars: true)))
        XCTAssertThrowsError(try service.save(feed(["a","b","c","d","e","f"], stars: true)))
        XCTAssertThrowsError(try RoutineFeedRule(languages: ["Rust"]).validated(for: .feed))
        XCTAssertThrowsError(try RoutineFeedRule(include: ["Café"], exclude: ["cafe"]).validated(for: .feed))
        XCTAssertThrowsError(try RoutineFeedRule(maximum: 101).validated(for: .feed))
        XCTAssertTrue(try storage.all(Routine.self).isEmpty)
    }

    func testAddingNewPrimarySourceToALegacyJobDoesNotReplayOlderURLs() async throws {
        let storage = try db()
        var old = feed([first])
        let xml = body([("1", "First story", "/story")])
        old.knownEntries = try RoutineFeeds.entries(Data(xml.utf8), for: old).map(\.id)
        try storage.save(old)
        let host = SampleFeedSource()
        await host.respond("a.example.org", xml)
        await host.respond("b.example.org", body([("unrelated", "Registered twice", "https://a.example.org/story?utm_source=other")]))
        let service = RoutineService(database: storage, fetch: { try await host.read($0) })
        old.sources = [second, first]
        try service.save(old)
        let run = try await service.run(old.id)
        XCTAssertEqual(run.entryCount, 0)
        XCTAssertNil(run.noteID)
        XCTAssertEqual(run.sourceReports?.map(\.matchedBefore), [1, 1])
    }

    func testLegacyIDsAndArticleLayoutRemainReadable() throws {
        var job = feed([first])
        let xml = body([("1", "Earlier", "/1")])
        let old = try XCTUnwrap(RoutineFeeds.entries(Data(xml.utf8), for: job).first)
        job.knownEntries = [old.id]
        let encoded = try JSONEncoder().encode(job)
        let restored = try JSONDecoder().decode(Routine.self, from: encoded)
        XCTAssertNil(restored.feedRule)
        XCTAssertEqual(restored.sources, [first])
        let sample = try RoutineFeedBatch.sample(restored, bodies: [Data(xml.utf8)])
        XCTAssertTrue(try sample.preview().kept.isEmpty)
        let text = #"{"title":"Earlier","detail":"Content","address":"https://example.org/1"}"#
        let article = try JSONDecoder().decode(NoteDigest.Article.self, from: Data(text.utf8))
        XCTAssertNil(article.source)
        XCTAssertNil(article.language)
        let digest = NoteDigest.reading(articles: [article], repositories: false, firstRun: true)
        XCTAssertEqual(digest.markdown, "## Recent headlines (1)\n\n### [Earlier](https://example.org/1)\n\nContent")
    }
}
