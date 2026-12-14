import XCTest
@testable import DaymarkCore

final class MeterTests: XCTestCase {
    private func calendar(_ zone: String) throws -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
        return value
    }

    private func run(_ provider: AgentProvider, at time: Date, profile: UUID? = nil,
                     usage: AgentUsage = AgentUsage()) -> AgentRun {
        var record = AgentRun(title: "Private title", agent: "Studio", provider: provider, model: "Private model",
                              request: AgentRequest(prompt: "Hidden question", profileID: profile))
        record.createdAt = time
        record.usage = usage
        return record
    }

    func testCalendarWindowsAndBoundaries() throws {
        for zone in ["America/Los_Angeles", "Asia/Seoul"] {
            let calendar = try calendar(zone)
            let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
            for window in MeterWindow.allCases {
                let current = window.interval(endingOn: now, calendar: calendar)
                let previous = window.interval(endingOn: now, calendar: calendar, previous: true)
                XCTAssertEqual(previous.upperBound, current.lowerBound)
                XCTAssertEqual(calendar.dateComponents([.day], from: current.lowerBound, to: current.upperBound).day, window.rawValue)
                XCTAssertEqual(calendar.component(.hour, from: current.lowerBound), 0)
                XCTAssertEqual(calendar.component(.hour, from: current.upperBound), 0)
                let first = run(.geminiCLI, at: current.lowerBound)
                let last = run(.codex, at: current.upperBound.addingTimeInterval(-1))
                let before = run(.external, at: previous.lowerBound)
                let rows = [first, last, before, run(.llamaCpp, at: current.upperBound),
                            run(.ollama, at: previous.lowerBound.addingTimeInterval(-1)),
                            run(.claude, at: current.lowerBound.addingTimeInterval(-1))]
                let report = MeterReport(runs: rows, window: window, now: now, calendar: calendar)
                XCTAssertEqual(report.runs.map(\.id), [last.id, first.id])
                XCTAssertEqual(report.comparisons.map(\.route), [.cli, .external])
                XCTAssertEqual(report.comparisons.map(\.previous.totals.runs), [1, 1])
                XCTAssertEqual(report.comparisons.map(\.current.totals.runs), [2, 0])
                XCTAssertEqual(report.filtered(by: .external).count, 0)
            }
        }
    }

    func testRoutesTokenAndCacheCoverage() throws {
        let now = Date()
        for provider in AgentProvider.allCases {
            let route = MeterRoute(provider)
            switch provider {
            case .claude, .codex, .geminiCLI, .antigravity: XCTAssertEqual(route, .cli)
            case .openAI, .anthropic, .gemini, .compatible: XCTAssertEqual(route, .api)
            case .omlx, .ollama, .llamaCpp, .lmStudio: XCTAssertEqual(route, .local)
            case .external: XCTAssertEqual(route, .external)
            }
        }
        let partial = run(.external, at: now, usage: AgentUsage(inputTokens: 55, estimatedCostUSD: 0.28))
        let missing = MeterSummary([partial])
        XCTAssertNil(missing.value(.tokens))
        XCTAssertNil(missing.cacheReadShare)
        XCTAssertEqual(missing.value(.estimatedUSD), 0.28)
        let empty = MeterSummary([])
        XCTAssertEqual(empty.value(.runs), 0)
        XCTAssertNil(empty.value(.estimatedUSD))
        let invalid = run(.geminiCLI, at: now, usage: AgentUsage(inputTokens: 1, outputTokens: 2, cachedInputTokens: 3, estimatedCostUSD: 1))
        let a = run(.codex, at: now, usage: AgentUsage(inputTokens: 80, outputTokens: 20, cachedInputTokens: 40, cacheWriteTokens: 5))
        let b = run(.omlx, at: now, usage: AgentUsage(inputTokens: 120, outputTokens: 30, estimatedCostUSD: 0))
        let c = run(.gemini, at: now, usage: AgentUsage(inputTokens: 20, outputTokens: 0, cachedInputTokens: 0))
        let all = MeterSummary([a, b, c, partial, invalid])
        XCTAssertEqual(all.value(.runs), 5)
        XCTAssertEqual(all.value(.tokens), 270)
        XCTAssertEqual(all.reporting(.tokens), 3)
        XCTAssertEqual(all.value(.estimatedUSD), 0.28)
        XCTAssertEqual(all.reporting(.estimatedUSD), 2)
        XCTAssertEqual(all.cacheReports, 2)
        XCTAssertEqual(all.cacheEligibleInput, 100)
        XCTAssertEqual(all.cacheReadShare, 0.4)
        XCTAssertEqual(all.cacheWrites, 5)
        XCTAssertEqual(all.writeReports, 1)
    }

    func testGroupsUseAgentTaskAndProfileIdentities() throws {
        let now = Date(), member = UUID(), task = UUID(), profile = UUID()
        var initial = run(.codex, at: now, profile: profile)
        initial.teamMemberID = member
        initial.teamMemberName = "Writer"
        initial.taskID = task
        var other = run(.codex, at: now, profile: UUID())
        other.teamMemberID = UUID()
        other.teamMemberName = "Writer"
        other.taskID = task
        var renamed = run(.codex, at: now, profile: profile)
        renamed.agent = "New Studio"
        renamed.teamMemberID = member
        renamed.teamMemberName = "Editor"
        let direct = run(.codex, at: now, profile: profile)
        let rows = [initial, other, renamed, direct]
        XCTAssertEqual(MeterGrouping.agent.groups(rows).map(\.runs.count), [2, 1, 1])
        XCTAssertEqual(MeterGrouping.connection.groups(rows).map(\.runs.count), [3, 1])
        XCTAssertEqual(MeterGrouping.provider.groups(rows).map(\.runs.count), [4])
        XCTAssertEqual(MeterGrouping.task.groups(rows).map(\.runs.count), [2, 2])
    }

    func testTargetValidationAndObservedProgress() throws {
        let now = Date(), profile = UUID()
        for amount in [-1.0, 0, Double.nan, Double.infinity, 0.01, 2e12] {
            XCTAssertThrowsError(try MeterTarget(profileID: profile, window: .week, metric: .tokens, limit: amount))
        }
        let target = try MeterTarget(profileID: profile, window: .week, metric: .estimatedUSD, limit: 0.30)
        let noData = target.progress(in: [], now: now)
        XCTAssertNil(noData.fraction)
        XCTAssertFalse(noData.incomplete)
        let rows = [run(.gemini, at: now, profile: profile, usage: AgentUsage(estimatedCostUSD: 0.1)),
                    run(.gemini, at: now, profile: profile, usage: AgentUsage(estimatedCostUSD: 0.2)),
                    run(.gemini, at: now, profile: profile),
                    run(.gemini, at: now, profile: UUID(), usage: AgentUsage(estimatedCostUSD: 20)),
                    run(.gemini, at: now.addingTimeInterval(-10 * 86400), profile: profile, usage: AgentUsage(estimatedCostUSD: 8))]
        let progress = target.progress(in: rows, now: now)
        XCTAssertEqual(progress.reported, 2)
        XCTAssertEqual(progress.runs, 3)
        XCTAssertTrue(progress.incomplete)
        XCTAssertEqual(progress.fraction, 1)
        let month = try MeterTarget(profileID: profile, window: .month, metric: .runs, limit: 2)
        let monthly = month.progress(in: rows, now: now)
        XCTAssertEqual(monthly.fraction, 2)
        XCTAssertFalse(monthly.incomplete)
    }

    func testTargetRelaunchBackupAndConflict() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("source.sqlite"))
        let profile = AgentProfile(provider: .geminiCLI)
        let old = try MeterTarget(profileID: profile.id, window: .week, metric: .runs, limit: 15)
        let edited = try MeterTarget(profileID: profile.id, window: .month, metric: .tokens, limit: 500)
        XCTAssertThrowsError(try old.save(in: db, replacing: nil))
        try db.save(profile)
        try old.save(in: db, replacing: nil)
        let reopened = try Database(url: db.url)
        XCTAssertEqual(try reopened.all(MeterTarget.self), [old])
        XCTAssertThrowsError(try edited.save(in: reopened, replacing: nil))
        try edited.save(in: reopened, replacing: old)
        XCTAssertThrowsError(try old.save(in: db, replacing: old))
        XCTAssertThrowsError(try old.remove(from: db))
        let backup = root.appendingPathComponent("backup.sqlite")
        try db.backup(to: backup)
        XCTAssertEqual(try Database(url: backup).all(MeterTarget.self), [edited])
        try db.delete(AgentProfile.self, id: profile.id)
        XCTAssertThrowsError(try old.save(in: db, replacing: edited))
        try edited.remove(from: db)
        XCTAssertEqual(try reopened.all(MeterTarget.self).count, 0)
    }

    func testCSVExportsOnlyCurrentScopeAndMeasurements() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var row = run(.geminiCLI, at: now, profile: UUID(), usage: AgentUsage(inputTokens: 12, outputTokens: 0, cachedInputTokens: 3, estimatedCostUSD: 0))
        row.agent = "=Private, name"
        row.output = "private output\ncredentials"
        row.destination = "private endpoint"
        row.teamMemberName = "private teammate"
        row.status = .completed
        let report = MeterReport(runs: [row, run(.external, at: now), run(.claude, at: now.addingTimeInterval(-15 * 86400))], window: .week, now: now)
        let header = "created_at_utc,route,provider,status,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,estimated_usd\r\n"
        XCTAssertEqual(report.csv(route: .cli), header + "2023-11-14T22:13:20Z,cli,gemini-cli,completed,12,0,3,,0.0\r\n")
        XCTAssertEqual(report.csv(route: .api), header)
        XCTAssertEqual(report.csv(route: nil).components(separatedBy: "\r\n").count, 4)
    }

    func testExportFileAndWorkspaceProtection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("workspace.sqlite"))
        let copy = root.appendingPathComponent("usage.csv")
        let alias = root.appendingPathComponent("symlink.csv")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: db.url)
        let report = MeterReport(runs: [], window: .week, now: Date())
        XCTAssertThrowsError(try report.writeCSV(route: nil, to: db.url, protecting: db.url))
        XCTAssertThrowsError(try report.writeCSV(route: nil, to: alias, protecting: db.url))
        for suffix in ["-wal", "-shm", "-journal"] {
            let path = URL(fileURLWithPath: db.url.path + suffix)
            XCTAssertThrowsError(try report.writeCSV(route: nil, to: path, protecting: db.url))
        }
        try report.writeCSV(route: nil, to: copy, protecting: db.url)
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), report.csv(route: nil))
        let permissions = try FileManager.default.attributesOfItem(atPath: copy.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }
}
