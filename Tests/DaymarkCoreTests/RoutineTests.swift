import XCTest
@testable import DaymarkCore

private struct RoutineSecrets: AgentSecrets {
    func read(_ profile: AgentProfile) throws -> String? { nil }
    func set(_ key: String?, for profile: AgentProfile) throws {}
}

private actor RoutineAgent: AgentTransporting {
    private(set) var messages: [String] = []
    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        messages.append(message)
        return AgentResponse(text: "Ready to review", model: "fixture")
    }
}

final class RoutineTests: XCTestCase {
    private let monday = "2026-12-14T00:00:00Z"

    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
    private func calendar(_ zone: String = "Asia/Seoul") -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: zone)!
        return cal
    }
    private func database() throws -> Database {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Database(url: dir.appendingPathComponent("routines.sqlite"))
    }
    private func fixture(_ action: RoutineAction, source: String = "") -> Routine {
        var item = Routine(title: action.title, action: action, schedule: .weekdays(minute: 540))
        item.timeZoneID = "Asia/Seoul"
        item.source = source
        return item
    }

    func testNextFireUsesPinnedZoneAndStrictlyFutureMinute() throws {
        let cal = calendar()
        let hourly = RoutineSchedule.cron("*/15 9-17 * * MON-FRI")
        XCTAssertEqual(try hourly.next(after: date(monday), calendar: cal), date("2026-12-14T00:15:00Z"))
        XCTAssertEqual(try hourly.next(after: date("2026-12-11T08:46:00Z"), calendar: cal), date(monday))
        XCTAssertEqual(try RoutineSchedule.daily(minute: 540).next(after: date(monday), calendar: cal), date("2026-12-15T00:00:00Z"))
        XCTAssertEqual(try RoutineSchedule.weekdays(minute: 540).next(after: date("2026-12-12T01:00:00Z"), calendar: cal), date(monday))
        let sunday = RoutineSchedule.cron("0 9 * DEC 7")
        XCTAssertEqual(try sunday.next(after: date(monday), calendar: cal), date("2026-12-20T00:00:00Z"))
        let leap = RoutineSchedule.cron("0 9 29 FEB *")
        XCTAssertEqual(try leap.next(after: date(monday), calendar: cal), date("2028-02-29T00:00:00Z"))
        let either = RoutineSchedule.cron("5,30 9 16 * MON")
        XCTAssertEqual(try either.next(after: date(monday), calendar: cal), date("2026-12-14T00:05:00Z"))
        XCTAssertEqual(try either.next(after: date("2026-12-14T01:00:00Z"), calendar: cal), date("2026-12-16T00:05:00Z"))
    }

    func testCronSkipsClockGapsAndDoesNotRepeatFallbackHour() throws {
        let ny = calendar("America/New_York")
        let spring = RoutineSchedule.cron("30 2 * * *")
        XCTAssertEqual(try spring.next(after: date("2026-03-08T05:00:00Z"), calendar: ny), date("2026-03-09T06:30:00Z"))
        let autumn = RoutineSchedule.cron("30 1 * * *")
        let first = try autumn.next(after: date("2026-11-01T04:00:00Z"), calendar: ny)
        XCTAssertEqual(first, date("2026-11-01T05:30:00Z"))
        XCTAssertEqual(try autumn.next(after: first, calendar: ny), date("2026-11-02T06:30:00Z"))
    }

    func testMalformedSchedulesAndSourcesFailBeforePersistence() throws {
        let db = try database()
        let service = RoutineService(database: db)
        for value in ["bad", "0 24 * * *", "60 * * * *", "0 0 * * 8", "*/0 * * * *",
                      "* 10-9 * * *", "* * * * MON,", "0 9 31 FEB *", "0 0 * * 1-3/0"] {
            XCTAssertThrowsError(try RoutineSchedule.cron(value).next(after: date(monday), calendar: calendar()), value)
        }
        XCTAssertThrowsError(try RoutineSchedule.interval(minutes: -1).next(after: Date()))
        for address in ["ftp://example.org/", "https://user:name@example.org", "https://example.org/rss?token=private"] {
            XCTAssertThrowsError(try service.save(fixture(.feed, source: address)))
        }
        XCTAssertThrowsError(try service.save(fixture(.githubStars, source: "owner/repo")))
        XCTAssertEqual(try db.all(Routine.self).count, 0)
    }

    func testRSSAndAtomParsingResolvesLinksAndRejectsInvalidDocuments() throws {
        let source = fixture(.feed, source: "https://example.org/news/feed")
        let rss = """
        <rss version="2.0"><channel><title>Stories</title>
        <item><guid>one</guid><title>한글 &amp; Design</title><description><![CDATA[<b>Summary</b>]]></description><link>/stories</link></item>
        <item><guid>one</guid><title>Duplicate</title></item><item><title>Other</title><link>file:///tmp/test</link></item>
        </channel></rss>
        """
        let stories = try RoutineFeeds.entries(Data(rss.utf8), for: source)
        XCTAssertEqual(stories.count, 2)
        XCTAssertEqual(stories.first?.title, "한글 & Design")
        XCTAssertEqual(stories.first?.detail, "Summary")
        XCTAssertEqual(stories.first?.url?.absoluteString, "https://example.org/stories")
        XCTAssertNil(stories.last?.url)
        let atom = """
        <feed xmlns="http://www.w3.org/2005/Atom"><entry><id>one</id>
        <title>New [[title]]</title><link rel="self" href="self.xml"/><link href="story/1"/>
        <summary type="html">A &lt;i&gt;detail&lt;/i&gt;</summary></entry></feed>
        """
        let articles = try RoutineFeeds.entries(Data(atom.utf8), for: source)
        XCTAssertEqual(articles.first?.detail, "A detail")
        XCTAssertEqual(articles.first?.url?.absoluteString, "https://example.org/news/story/1")
        let result = RoutineDigest.feed(source, entries: articles, at: Date())
        XCTAssertFalse(result.note?.body.contains("[[title]]") == true)
        for invalid in ["<html>oops</html>", "<rss><channel>", "<!DOCTYPE rss><rss/>"] {
            XCTAssertThrowsError(try RoutineFeeds.entries(Data(invalid.utf8), for: source))
        }
    }

    func testGitHubDigestDeduplicatesAndPreservesNotesAfterDelete() async throws {
        let db = try database()
        let repos = #"[{"id":7,"full_name":"test/a","html_url":"https://github.com/test/a","description":"Demo"},{"id":7,"full_name":"test/b","html_url":"https://github.com/test/b"}]"#
        let service = RoutineService(database: db, fetch: { request in
            XCTAssertEqual(request.url?.host, "api.github.com")
            XCTAssertEqual(request.url?.path, "/users/sample/starred")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            return Data(repos.utf8)
        })
        let job = try service.save(fixture(.githubStars, source: "sample"))
        let first = try await service.run(job.id)
        let next = try await service.run(job.id)
        XCTAssertEqual(first.status, .succeeded)
        XCTAssertEqual(first.entryCount, 1)
        XCTAssertNotNil(first.noteID)
        XCTAssertEqual(next.entryCount, 0)
        XCTAssertNil(next.noteID)
        XCTAssertEqual(try db.all(Note.self).count, 1)
        XCTAssertTrue(try db.all(Note.self)[0].body.contains("test/a"))
        try service.delete(job.id)
        XCTAssertEqual(try db.all(RoutineRun.self).count, 0)
        XCTAssertEqual(try db.all(Note.self).count, 1)
    }

    func testTwoConnectionsClaimDueWorkOnceAndCoalesceMissedIntervals() async throws {
        let db = try database()
        let now = date(monday)
        var item = fixture(.feed, source: "https://example.org/feed")
        item.schedule = .interval(minutes: 30)
        let data = Data("<rss><channel><item><title>Fresh</title><guid>7</guid></item></channel></rss>".utf8)
        let a = RoutineService(database: db, fetch: { _ in try await Task.sleep(for: .milliseconds(40)); return data })
        let b = RoutineService(database: try Database(url: db.url), fetch: { _ in try await Task.sleep(for: .milliseconds(40)); return data })
        let saved = try a.save(item, now: now)
        let later = now.addingTimeInterval(7300)
        async let one: Void = a.tick(at: later)
        async let two: Void = b.tick(at: later)
        _ = await (one, two)
        await a.tick(at: later)
        XCTAssertEqual(try db.all(RoutineRun.self).count, 1)
        XCTAssertEqual(try db.all(Note.self).count, 1)
        XCTAssertEqual(try db.get(Routine.self, id: saved.id)?.nextRun, now.addingTimeInterval(9000))
    }

    func testPauseManualRunAndTaskDigest() async throws {
        let db = try database()
        var task = WorkItem(title: "Check design")
        task.day = try XCTUnwrap(TaskCapture.date("2026-12-14", calendar: Calendar(identifier: .gregorian)))
        task.minute = 570
        task.notes = "Private notes"
        var closed = WorkItem(title: "Ship")
        closed.completedAt = date(monday)
        var due = WorkItem(title: "Pay invoice")
        due.deadline = date(monday).addingTimeInterval(-86400)
        try db.save(task)
        try db.save(closed)
        try db.save(due)
        let service = RoutineService(database: db)
        let job = try service.save(fixture(.dayPlan), now: date(monday))
        try service.setEnabled(false, id: job.id)
        await service.tick(at: date("2026-12-21T00:00:00Z"))
        XCTAssertTrue(try db.all(RoutineRun.self).isEmpty)
        let result = try await service.run(job.id, now: date(monday))
        XCTAssertEqual(result.entryCount, 2)
        let note = try XCTUnwrap(db.get(Note.self, id: XCTUnwrap(result.noteID)))
        XCTAssertTrue(note.body.contains("**09:30** Check design"))
        XCTAssertTrue(note.body.contains("Pay invoice **Overdue**"))
        XCTAssertFalse(note.body.contains("Private notes"))
        XCTAssertNil(try db.get(Routine.self, id: job.id)?.nextRun)
        try service.setEnabled(true, id: job.id, now: date(monday))
        XCTAssertEqual(try db.get(Routine.self, id: job.id)?.nextRun, date("2026-12-15T00:00:00Z"))
        let wrap = try service.save(fixture(.wrapUp))
        _ = try await service.run(wrap.id, now: date(monday))
        XCTAssertTrue(try db.all(Note.self)[0].body.contains("Ship"))
    }

    func testFailuresDoNotPublishAndDoNotRetryTheSameOccurrence() async throws {
        let db = try database()
        let service = RoutineService(database: db, fetch: { _ in throw DaymarkError("Offline") })
        let job = try service.save(fixture(.feed, source: "https://example.org/rss"), now: date(monday))
        let fire = try XCTUnwrap(job.nextRun)
        await service.tick(at: fire)
        await service.tick(at: fire)
        let records = try db.all(RoutineRun.self)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.status, .failed)
        XCTAssertEqual(records.first?.summary, "Offline")
        XCTAssertTrue(try db.all(Note.self).isEmpty)
        XCTAssertEqual(try db.get(Routine.self, id: job.id)?.nextRun, date("2026-12-16T00:00:00Z"))
    }

    func testScheduledAgentPinsItsConnectionAndRespectsModuleState() async throws {
        let db = try database()
        let transport = RoutineAgent()
        let agents = AgentService(database: db, secrets: RoutineSecrets(), transport: transport)
        var profile = try agents.saveProfile(AgentProfile(provider: .llamaCpp, model: "test"))
        let service = RoutineService(database: db, agents: agents, fetch: { _ in throw DaymarkError("Unexpected feed") })
        var job = fixture(.agent)
        job.profileID = profile.id
        job.prompt = "Make a list"
        let saved = try service.save(job, now: date(monday))
        await service.tick(at: try XCTUnwrap(saved.nextRun))
        let record = try XCTUnwrap(db.all(RoutineRun.self).first)
        XCTAssertEqual(record.status, .succeeded)
        XCTAssertEqual(try db.get(AgentRun.self, id: XCTUnwrap(record.agentRunID))?.status, .completed)
        let disabled = RoutineService(database: db, agentsEnabled: false, agents: agents, fetch: { _ in Data() })
        let skipped = try await disabled.run(job.id)
        XCTAssertEqual(skipped.status, .failed)
        profile.model = "other"
        try agents.saveProfile(profile)
        let changed = try await service.run(job.id)
        XCTAssertEqual(changed.status, .failed)
        let messages = await transport.messages
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue(messages[0].contains("Make a list"))
    }
}
