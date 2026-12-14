import XCTest
import DaymarkCore

final class CalendarIntegrationTests: XCTestCase {
    private func calendar(_ zone: String = "Asia/Seoul") -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: zone)!
        return cal
    }
    private func instant(_ text: String) -> Date {
        ISO8601DateFormatter().date(from: text)!
    }

    func testOvernightProjectionUsesLocalMinutesAndStableOpaqueIDs() throws {
        let cal = calendar()
        let day = instant("2026-12-14T00:00:00+09:00")
        let span = CalendarBusySpan(key: "private-identifier", title: "Private meeting",
                                    start: instant("2026-12-14T23:35:56+09:00"), end: instant("2026-12-15T00:05:12+09:00"))
        let window = DateInterval(start: day, duration: 2 * 86400)
        let items = span.blocks(in: window, calendar: cal)
        XCTAssertEqual(items.map(\.minute), [1415, 0])
        XCTAssertEqual(items.map(\.duration), [25, 6])
        XCTAssertEqual(items.map(\.title), ["Busy", "Busy"])
        XCTAssertEqual(items.last?.day, instant("2026-12-15T00:00:00+09:00"))
        XCTAssertTrue(items.allSatisfy { CalendarBusySpan.isBlock($0.id) })
        XCTAssertFalse(CalendarBusySpan.isBlock(WorkItem(title: "Task").id))
        XCTAssertNotEqual(items[0].id, items[1].id)
        let visible = span.blocks(in: window, calendar: cal, showTitles: true)
        XCTAssertEqual(visible.map(\.id), items.map(\.id))
        XCTAssertEqual(visible[0].title, "Private meeting")
        let body = String(decoding: try Database.encoder().encode(items), as: UTF8.self)
        XCTAssertFalse(body.contains("private-identifier"))
        XCTAssertFalse(body.contains("Private meeting"))
    }

    func testClipAndIdenticalEndNeverLeakPastMidnight() {
        let cal = calendar()
        let day = instant("2026-12-14T00:00:00+09:00")
        let tomorrow = Planner(calendar: cal).addingDays(1, to: day)
        let span = CalendarBusySpan(key: "m", start: day.addingTimeInterval(-3600), end: tomorrow)
        let onlyToday = DateInterval(start: day, end: tomorrow)
        let items = span.blocks(in: onlyToday, calendar: cal)
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].minute, 0)
        XCTAssertEqual(items[0].duration, 1440)
        XCTAssertTrue(span.blocks(in: DateInterval(start: tomorrow, duration: 86400), calendar: cal).isEmpty)
        let invalid = CalendarBusySpan(key: "m", start: day, end: day)
        XCTAssertTrue(invalid.blocks(in: onlyToday, calendar: cal).isEmpty)
    }

    func testAllDayEventsRequireUserOptInEvenOnShortDays() {
        let cal = calendar("America/Los_Angeles")
        let day = instant("2026-03-08T00:00:00-08:00")
        let tomorrow = instant("2026-03-09T00:00:00-07:00")
        let span = CalendarBusySpan(key: "away", start: day, end: tomorrow, allDay: true)
        let window = DateInterval(start: day, end: tomorrow)
        XCTAssertTrue(span.blocks(in: window, calendar: cal).isEmpty)
        let blocks = span.blocks(in: window, calendar: cal, includeAllDay: true)
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(blocks.first?.duration, 1440)
    }

    func testRepeatedHourReservesBothCivilRanges() {
        let cal = calendar("America/Los_Angeles")
        let day = instant("2026-11-01T00:00:00-07:00")
        let span = CalendarBusySpan(key: "fold", start: instant("2026-11-01T01:40:00-07:00"),
                                    end: instant("2026-11-01T01:20:00-08:00"))
        let items = span.blocks(in: DateInterval(start: day, duration: 25 * 3600), calendar: cal)
        XCTAssertEqual(items.first?.minute, 60)
        XCTAssertEqual(items.first?.duration, 60)
    }

    func testPlannerTreatsOverlaysAsFixedAndOnlyMovesRealTasks() {
        let cal = calendar()
        let day = instant("2026-12-14T00:00:00+09:00")
        let span = CalendarBusySpan(key: "busy", start: day.addingTimeInterval(9 * 3600),
                                    end: day.addingTimeInterval(10 * 3600 + 5 * 60))
        let blocks = span.blocks(in: DateInterval(start: day, duration: 86400), calendar: cal)
        let task = WorkItem(title: "Open task")
        let planner = Planner(calendar: cal)
        let preview = planner.preview(tasks: blocks + [task], request: PlannerRequest(day: day, now: day))
        XCTAssertEqual(preview.changes.map(\.id), [task.id])
        XCTAssertEqual(preview.changes.first?.after.minute, 615)
        var overlap = task
        overlap.day = day
        overlap.minute = 600
        XCTAssertEqual(planner.warnings(for: overlap, tasks: blocks).count, 1)
        XCTAssertEqual(planner.day(day, tasks: blocks + [overlap]).conflictMinutes, 5)
    }

    func testExportUsesUTCForTimesAndExclusiveEndsForUntimedTasks() throws {
        let cal = calendar()
        let day = instant("2026-12-14T00:00:00+09:00")
        var timed = WorkItem(title: "Review")
        timed.day = day; timed.minute = 450; timed.duration = 45
        timed.notes = "Private notes"
        var untimed = WorkItem(title: "Post card")
        untimed.day = day
        let busy = CalendarBusySpan(key: "a", title: "Hidden", start: day, end: day.addingTimeInterval(3600))
        let overlay = busy.blocks(in: DateInterval(start: day, duration: 86400), calendar: cal, showTitles: true)
        let items = overlay + [timed, untimed, timed, WorkItem(title: "Inbox")]
        let output = String(decoding: try CalendarTaskExport.document(tasks: items, now: day, calendar: cal), as: UTF8.self)
        XCTAssertTrue(output.hasPrefix("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n"))
        XCTAssertTrue(output.hasSuffix("END:VCALENDAR\r\n"))
        XCTAssertEqual(output.components(separatedBy: "BEGIN:VEVENT").count, 3)
        XCTAssertTrue(output.contains("DTSTAMP:20261213T150000Z"))
        XCTAssertTrue(output.contains("DTSTART:20261213T223000Z\r\nDTEND:20261213T231500Z\r\nTRANSP:OPAQUE"))
        XCTAssertTrue(output.contains("DTSTART;VALUE=DATE:20261214\r\nDTEND;VALUE=DATE:20261215\r\nTRANSP:TRANSPARENT"))
        XCTAssertTrue(output.contains("UID:\(timed.id.uuidString.lowercased())@app.daymark.workspace"))
        for hidden in ["Private notes","Hidden","Inbox"] { XCTAssertFalse(output.contains(hidden)) }
        XCTAssertThrowsError(try CalendarTaskExport.document(tasks: overlay))
    }

    func testEscapingAndUTF8FoldingResistExtraProperties() throws {
        var item = WorkItem(title: String(repeating: "🖌️ 서울 ", count: 40) + ",;\\")
        item.day = instant("2026-12-14T10:00:00Z")
        item.notes = "hello\r\nBEGIN:VALARM\nTRIGGER:-PT1M\rEND:VALARM\u{0000}"
        let data = try CalendarTaskExport.document(tasks: [item], includeNotes: true)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        for line in text.components(separatedBy: "\r\n") {
            XCTAssertLessThanOrEqual(line.utf8.count, 75)
        }
        XCTAssertTrue(text.contains("\r\n "))
        XCTAssertFalse(text.contains("\r\nBEGIN:VALARM"))
        let logical = text.replacingOccurrences(of: "\r\n ", with: "")
        XCTAssertTrue(logical.contains("SUMMARY:" + String(repeating: "🖌️ 서울 ", count: 40) + "\\,\\;\\\\"))
        XCTAssertTrue(logical.contains("DESCRIPTION:hello\\nBEGIN:VALARM\\nTRIGGER:-PT1M\\nEND:VALARM\r\n"))
    }

    func testExportRejectsSkippedClockTimes() {
        let cal = calendar("America/New_York")
        var item = WorkItem(title: "Time change")
        item.day = instant("2026-03-08T00:00:00-05:00")
        item.minute = 150
        XCTAssertThrowsError(try CalendarTaskExport.document(tasks: [item], calendar: cal))
    }
}
