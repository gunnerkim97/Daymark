import XCTest
@testable import DaymarkCore

final class ConnectionReportTests: XCTestCase {
    private let profile = AgentProfile(name: "Work", provider: .geminiCLI, model: "gemini-4-neon")
    private let now = Date(timeIntervalSince1970: 1_785_500_000)

    private func fixture(_ seconds: Int?, output: Int? = nil, status: AgentStatus = .completed,
                         role: AgentRole = .writer, model: String = "gemini-4-neon") -> AgentRun {
        var row = AgentRun(title: "Draft", agent: profile.name, provider: profile.provider, model: model,
                           request: .init(prompt: "Private", profileID: profile.id, role: role))
        row.createdAt = now.addingTimeInterval(-500)
        row.updatedAt = now
        row.status = status
        row.finishedAt = status.isTerminal ? now : nil
        row.startedAt = seconds.map { now.addingTimeInterval(-Double($0)) }
        row.usage.outputTokens = output
        return row
    }

    func testCompletedTimesArePairedWithReportedSize() throws {
        let rows = [fixture(12, output: 1200), fixture(3, output: 300), fixture(7, output: 700), fixture(8),
                    fixture(14, output: 1900, status: .failed)]
        let all = ConnectionReport(runs: rows, profiles: [profile], now: now)
        let group = try XCTUnwrap(all.groups.first)
        XCTAssertEqual(group.completed, 4)
        XCTAssertEqual(group.failed, 1)
        XCTAssertEqual(group.completionRate, 0.8)
        let timing = try XCTUnwrap(group.models.first)
        XCTAssertEqual(timing.medianSeconds, 7.5)
        XCTAssertEqual(timing.medianOutputTokens, 700)
        XCTAssertEqual(timing.reportingOutput, 3)
        XCTAssertEqual(timing.sampled, 4)
        let many = ConnectionReport(runs: rows, profiles: [profile], length: .from500, now: now)
        XCTAssertEqual(many.groups.first?.completionRate, 0.8)
        XCTAssertEqual(many.sampled, 2)
        XCTAssertEqual(many.groups.first?.models.first?.medianSeconds, 9.5)
        XCTAssertEqual(many.groups.first?.models.first?.medianOutputTokens, 950)
        XCTAssertEqual(many.groups.first?.count(.timed), 2)
        XCTAssertEqual(many.groups.first?.attempts.filter { $0.matches(.timed) }.count, 2)
    }

    func testOutcomeCountsExcludeCancellationAndOpenAttempts() throws {
        var failed = fixture(11, status: .failed)
        failed.createdAt = now.addingTimeInterval(-999)
        var prior = fixture(8, status: .failed)
        prior.finishedAt = now.addingTimeInterval(-127)
        let rows = [fixture(10, status: .running), fixture(nil, status: .cancelled),
                    fixture(nil, status: .queued), fixture(21, status: .blocked)]
        let noResult = try XCTUnwrap(ConnectionReport(runs: rows, profiles: [profile], now: now).groups.first)
        XCTAssertNil(noResult.completionRate)
        XCTAssertEqual(noResult.active, 3)
        XCTAssertEqual(noResult.cancelled, 1)
        XCTAssertEqual(noResult.models.count, 0)
        let errors = try XCTUnwrap(ConnectionReport(runs: rows + [failed, prior], profiles: [profile], now: now).groups.first)
        XCTAssertEqual(errors.completionRate, 0)
        XCTAssertEqual(errors.latestFailure?.id, failed.id)
        XCTAssertEqual(errors.failed, 2)
        for filter in ConnectionReport.Filter.allCases {
            XCTAssertEqual(errors.count(filter), errors.attempts.filter { $0.matches(filter) }.count)
        }
    }

    func testMissingDurationsReversedClockAndInvalidCountersRemainUnknown() throws {
        var missingEnd = fixture(4, output: 14)
        missingEnd.finishedAt = nil
        let absent = [missingEnd, fixture(nil), fixture(-2, output: 2)]
        let timing = try XCTUnwrap(ConnectionReport(runs: absent, profiles: [], now: now).groups.first?.models.first)
        XCTAssertEqual(timing.completed, 3)
        XCTAssertEqual(timing.timed, 0)
        XCTAssertNil(timing.medianSeconds)
        XCTAssertNil(timing.medianOutputTokens)
        var rows = [fixture(0, output: 0), fixture(3, output: -5)]
        rows[1].usage.inputTokens = 50
        let zero = try XCTUnwrap(ConnectionReport(runs: rows, profiles: [], length: .under500, now: now).groups.first?.models.first)
        XCTAssertEqual(zero.medianSeconds, 0)
        XCTAssertEqual(zero.medianOutputTokens, 0)
        XCTAssertEqual(zero.sampled, 1)
        XCTAssertEqual(zero.timed, 2)
    }

    func testAliasesAndRetiredConnectionsKeepSeparateSamplesAndStableGroups() throws {
        var updated = profile
        updated.name = "Edited"
        let a = fixture(20)
        let b = fixture(4, model: "gemini-4-carbon")
        let failed = fixture(6, status: .failed, model: "auto")
        var duplicate = fixture(50)
        duplicate.profileID = UUID()
        duplicate.agent = updated.name
        var external = fixture(33)
        external.provider = .external
        var orphan = fixture(11)
        orphan.profileID = nil
        let inputs = [a, b, failed, duplicate, external, orphan]
        let report = ConnectionReport(runs: inputs, profiles: [updated], now: now)
        XCTAssertEqual(report.groups.count, 2)
        XCTAssertEqual(report.attempts, 4)
        let row = try XCTUnwrap(report.groups.first { $0.id == profile.id })
        XCTAssertEqual(row.name, updated.name)
        XCTAssertEqual(row.completed, 2)
        XCTAssertEqual(row.resolved, 3)
        XCTAssertEqual(Set(row.models.map(\.id)), ["gemini-4-carbon", "gemini-4-neon"])
        XCTAssertEqual(row.models.first { $0.id == b.model }?.medianSeconds, 4)
        XCTAssertEqual(report.groups.first { $0.id == duplicate.profileID }?.isSaved, false)
        let reverse = ConnectionReport(runs: Array(inputs.reversed()), profiles: [updated], now: now)
        XCTAssertEqual(reverse.groups.map(\.id), report.groups.map(\.id))
        XCTAssertEqual(reverse.groups.flatMap(\.attempts).map(\.id), report.groups.flatMap(\.attempts).map(\.id))
    }

    func testRoleTaskAndCivilPeriodFilterBeforeCalculatingOutcomes() throws {
        let task = UUID()
        for zone in ["America/New_York", "Asia/Seoul"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let date = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 20)))
            let span = MeterWindow.week.interval(endingOn: date, calendar: calendar)
            var inside = fixture(12)
            inside.taskID = task
            inside.createdAt = span.lowerBound
            var before = fixture(20)
            before.taskID = task
            before.createdAt = span.lowerBound.addingTimeInterval(-1)
            var tomorrow = fixture(23)
            tomorrow.taskID = task
            tomorrow.createdAt = span.upperBound
            var excluded = fixture(10, role: .reviewer)
            excluded.taskID = task
            excluded.createdAt = inside.createdAt
            var otherTask = fixture(10)
            otherTask.taskID = UUID()
            otherTask.createdAt = inside.createdAt
            let report = ConnectionReport(runs: [before, inside, tomorrow, excluded, otherTask], profiles: [],
                                          period: .week, role: .writer, taskID: task, now: date, calendar: calendar)
            XCTAssertEqual(report.groups.count, 1)
            XCTAssertEqual(report.attempts, 1)
            XCTAssertEqual(report.groups.first?.attempts.first?.id, inside.id)
            XCTAssertEqual(report.longestMedian, 12)
            XCTAssertEqual(report.interval, span)
        }
    }

    func testLengthBoundariesApplyOnlyToTheTimedSample() throws {
        let values: [Int?] = [0, 499, 500, 1999, 2000, nil]
        let rows = values.map { fixture(10, output: $0) }
        for (size, expected) in [(ConnectionReport.Length.all, 6), (.under500, 2), (.from500, 2), (.from2000, 1)] {
            let report = ConnectionReport(runs: rows, profiles: [], period: .all, length: size, now: now)
            XCTAssertEqual(report.attempts, 6)
            XCTAssertEqual(report.sampled, expected)
            XCTAssertNil(report.interval)
        }
    }
}
