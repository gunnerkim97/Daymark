import XCTest
@testable import DaymarkCore

final class LibraryDigestTests: XCTestCase {
    private let instant = ISO8601DateFormatter().date(from: "2026-12-14T01:10:00Z")!

    private func routine(_ action: RoutineAction, zone: String = "Asia/Seoul") -> Routine {
        var job = Routine(title: action.title, action: action, schedule: .daily(minute: 510))
        job.timeZoneID = zone
        return job
    }

    func testWrapUpTreatsPlansAsCivilDaysAndCompletionsAsInstants() throws {
        var scheduled = WorkItem(title: "Edit layout")
        scheduled.day = try XCTUnwrap(TaskCapture.date("2026-12-14", calendar: Calendar(identifier: .gregorian)))
        scheduled.minute = 510
        var done = WorkItem(title: "Pick cover")
        done.completedAt = instant

        for (zone, minute, index) in [("Asia/Seoul", 610, 1), ("America/New_York", 1210, 2)] {
            let report = RoutineDigest.tasks(routine(.wrapUp, zone: zone), items: [scheduled, done], at: instant)
            guard case let .tasks(groups, minutes) = report.note?.displayDigest else {
                throw DaymarkError("Missing wrap-up")
            }
            XCTAssertNil(minutes)
            XCTAssertEqual(groups.map(\.kind), [.finished, .remaining, .tomorrow])
            XCTAssertEqual(groups[0].rows.first?.status, .finished)
            XCTAssertEqual(groups[0].rows.first?.minute, minute)
            XCTAssertEqual(groups[index].rows.first?.taskID, scheduled.id)
            XCTAssertEqual(groups[index].rows.first?.minute, 510)
            XCTAssertEqual(groups[index].rows.first?.status, .open)
            XCTAssertEqual(report.count, 2)
        }
    }

    func testPlanRetainsOrderAndTotalsAcrossTheSectionLimit() throws {
        let day = try XCTUnwrap(TaskCapture.date("2026-12-14", calendar: Calendar(identifier: .gregorian)))
        var tasks = (0..<105).map { index in
            var item = WorkItem(title: "Task \(index)")
            item.day = day
            item.minute = 600 - index
            item.duration = 15
            return item
        }
        var due = WorkItem(title: "Check figures")
        due.deadline = day
        tasks.append(due)
        let report = RoutineDigest.tasks(routine(.dayPlan), items: tasks, at: instant)
        guard case let .tasks(groups, minutes) = report.note?.displayDigest else {
            throw DaymarkError("Missing plan")
        }
        XCTAssertEqual(minutes, 105 * 15)
        XCTAssertEqual(groups.map(\.count), [105, 1])
        XCTAssertEqual(groups[0].rows.count, 100)
        XCTAssertEqual(groups[0].rows.first?.title, "Task 104")
        XCTAssertEqual(groups[1].rows.first?.status, .dueToday)
        XCTAssertEqual(report.count, 106)
        XCTAssertTrue(report.note?.body.contains("Showing the first 100 tasks.") == true)
        XCTAssertFalse(report.note?.body.contains("•") == true)
    }

    func testSnapshotRoundTripTextEditAndPortableMarkdown() throws {
        var item = WorkItem(title: "Read draft")
        item.day = try XCTUnwrap(TaskCapture.date("2026-12-14", calendar: Calendar(identifier: .gregorian)))
        item.notes = "Only in the original task"
        let report = RoutineDigest.tasks(routine(.dayPlan), items: [item], at: instant)
        let note = try XCTUnwrap(report.note)
        let json = try Database.encoder().encode(note)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains(item.notes))
        var copy = try Database.decoder().decode(Note.self, from: json)
        copy.tags.append("priority")
        XCTAssertEqual(copy.displayDigest, note.digest)
        copy.body += "\n\nMy edits"
        XCTAssertNil(copy.digest)
        copy.digest = note.digest
        XCTAssertNil(copy.displayDigest)
        let portable = try LibraryDocuments.markdown(note)
        XCTAssertFalse(portable.contains("\ndigest:"))
        XCTAssertTrue(portable.contains("## Today’s plan (1)"))
        XCTAssertEqual(try LibraryDocuments.parse(portable, filename: "Plan.md").body, note.body)
    }

    func testReadingCardsEscapeUntrustedMarkdownAndUseOnlyWebsiteLinks() throws {
        let source = routine(.feed)
        let entries = [
            RoutineEntry(key: "1", title: "[Open](daymark-note://123)", detail: "[[Private]]\n## Heading",
                         url: URL(string: "daymark-note://123")),
            RoutineEntry(key: "2", title: "Read me", detail: "", url: URL(string: "https://example.org/story(2)"))
        ]
        let note = try XCTUnwrap(RoutineDigest.feed(source, entries: entries, at: instant).note)
        guard case let .reading(articles, repositories, firstRun) = note.displayDigest else {
            throw DaymarkError("Missing feed")
        }
        XCTAssertFalse(repositories)
        XCTAssertTrue(firstRun)
        XCTAssertEqual(articles.count, 2)
        XCTAssertNil(articles[0].website)
        XCTAssertEqual(articles[1].website?.host, "example.org")
        XCTAssertFalse(note.body.contains("[[Private]]"))
        XCTAssertFalse(note.body.contains("[Open]("))
        XCTAssertTrue(note.body.contains("story%282%29"))
        let invalid = NoteDigest.Article(title: "Bad address", detail: "", address: "daymark-note://123")
        XCTAssertFalse(NoteDigest.reading(articles: [invalid], repositories: false, firstRun: true).isValid)
    }

    func testStarsShowOnlyNewRepositoriesAfterFirstRun() throws {
        var job = routine(.githubStars)
        job.source = "sample"
        let old = RoutineEntry(key: "1", title: "sample/doc", detail: "Reference", url: nil)
        let new = RoutineEntry(key: "2", title: "sample/ui", detail: "UI", url: URL(string: "https://github.com/sample/ui"))
        job.knownEntries = [old.id]
        let report = RoutineDigest.feed(job, entries: [new, old], at: instant)
        guard case let .reading(articles, repositories, firstRun) = report.note?.displayDigest else {
            throw DaymarkError("Missing stars")
        }
        XCTAssertTrue(repositories)
        XCTAssertFalse(firstRun)
        XCTAssertEqual(articles.map(\.title), ["sample/ui"])
        XCTAssertEqual(articles[0].website?.host, "github.com")
        XCTAssertEqual(report.summary, "Saved 1 new repository")
    }
}
