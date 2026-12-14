import Foundation

/// The recorded provider identifies a route. A CLI can use several billing modes.
public enum MeterRoute: String, CaseIterable, Sendable {
    case cli, api, local, external

    public init(_ provider: AgentProvider) {
        if provider.isCLI { self = .cli }
        else if provider.isLocal { self = .local }
        else if provider == .external { self = .external }
        else { self = .api }
    }
}

public enum MeterWindow: Int, CaseIterable, Codable, Sendable {
    case week = 7, month = 30

    /// Includes today, in the viewer's calendar. Consecutive ranges share no day,
    /// even on a transition to or from daylight saving time.
    public func interval(endingOn today: Date, calendar: Calendar = .current, previous: Bool = false) -> Range<Date> {
        let day = calendar.startOfDay(for: today)
        let offset = previous ? rawValue : 0
        let start = calendar.date(byAdding: .day, value: 1 - offset - rawValue, to: day) ?? day
        let end = calendar.date(byAdding: .day, value: 1 - offset, to: day) ?? day
        return start..<end
    }
}

public enum MeterMetric: String, CaseIterable, Codable, Sendable {
    case runs, tokens, estimatedUSD
}

public struct MeterSummary: Sendable {
    public let totals: AgentUsageTotals
    public let cacheReports: Int
    public let cacheEligibleInput: Int
    public let cacheWrites: Int
    public let writeReports: Int

    public init(_ runs: [AgentRun]) {
        totals = AgentUsageTotals(runs)
        var reports = 0, eligible = 0, writes = 0, writing = 0
        for run in runs {
            let usage = run.usage
            guard let input = usage.inputTokens, usage.outputTokens != nil, (try? usage.validate()) != nil else { continue }
            if usage.cachedInputTokens != nil {
                reports += 1
                eligible += input
            }
            if let count = usage.cacheWriteTokens {
                writing += 1
                writes += count
            }
        }
        cacheReports = reports
        cacheEligibleInput = eligible
        cacheWrites = writes
        writeReports = writing
    }

    public var cacheReadShare: Double? {
        guard cacheEligibleInput > 0 else { return nil }
        return Double(totals.cachedInputTokens) / Double(cacheEligibleInput)
    }

    public func reporting(_ metric: MeterMetric) -> Int {
        switch metric {
        case .runs: return totals.runs
        case .tokens: return totals.metered
        case .estimatedUSD: return totals.priced
        }
    }

    /// Zero runs is a known quantity. Missing measurements are unknown.
    public func value(_ metric: MeterMetric) -> Double? {
        switch metric {
        case .runs: return Double(totals.runs)
        case .tokens: return totals.metered > 0 ? Double(totals.totalTokens) : nil
        case .estimatedUSD: return totals.priced > 0 ? totals.estimatedCostUSD : nil
        }
    }
}

public struct MeterComparison: Identifiable, Sendable {
    public var id: MeterRoute { route }
    public let route: MeterRoute
    public let current: MeterSummary
    public let previous: MeterSummary
}

public struct MeterReport: Sendable {
    public let current: Range<Date>
    public let previous: Range<Date>
    public let comparisons: [MeterComparison]
    public let runs: [AgentRun]

    public init(runs: [AgentRun], window: MeterWindow, now: Date, calendar: Calendar = .current) {
        let current = window.interval(endingOn: now, calendar: calendar)
        let previous = window.interval(endingOn: now, calendar: calendar, previous: true)
        self.current = current
        self.previous = previous
        self.runs = runs.filter { current.contains($0.createdAt) }.sorted {
            $0.createdAt == $1.createdAt ? $0.id.uuidString < $1.id.uuidString : $0.createdAt > $1.createdAt
        }
        let byRoute = Dictionary(grouping: self.runs) { MeterRoute($0.provider) }
        let prior = Dictionary(grouping: runs.filter { previous.contains($0.createdAt) }) { MeterRoute($0.provider) }
        comparisons = MeterRoute.allCases.compactMap { route in
            guard byRoute[route] != nil || prior[route] != nil else { return nil }
            return MeterComparison(route: route, current: MeterSummary(byRoute[route] ?? []),
                                   previous: MeterSummary(prior[route] ?? []))
        }
    }

    public func filtered(by route: MeterRoute?) -> [AgentRun] {
        guard let route else { return runs }
        return runs.filter { MeterRoute($0.provider) == route }
    }

    public static func measurements(of run: AgentRun) -> AgentUsage {
        (try? run.usage.validate()) != nil ? run.usage : AgentUsage()
    }

    public func writeCSV(route: MeterRoute?, to url: URL, protecting database: URL) throws {
        let workspace = database.resolvingSymlinksInPath().path
        let destination = url.resolvingSymlinksInPath().path
        let protected = [workspace, workspace + "-shm", workspace + "-wal", workspace + "-journal"]
        guard url.isFileURL, !protected.contains(destination) else {
            throw DaymarkError("Choose a file separate from the working database.")
        }
        try Data(csv(route: route).utf8).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Closed set of enum values, timestamps and numbers only. No user-supplied
    /// strings, record IDs, model names, endpoints or file paths enter the file.
    public func csv(route: MeterRoute?) -> String {
        var result = "created_at_utc,route,provider,status,input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,estimated_usd\r\n"
        for run in filtered(by: route) {
            let usage = Self.measurements(of: run)
            let fields: [String] = [
                run.createdAt.ISO8601Format(), MeterRoute(run.provider).rawValue, run.provider.rawValue, run.status.rawValue,
                usage.inputTokens.map { String($0) } ?? "", usage.outputTokens.map { String($0) } ?? "",
                usage.cachedInputTokens.map { String($0) } ?? "", usage.cacheWriteTokens.map { String($0) } ?? "",
                usage.estimatedCostUSD.map { String($0) } ?? ""
            ]
            result += fields.joined(separator: ",") + "\r\n"
        }
        return result
    }
}

/// Prefer immutable identities to connection names. External reporters may
/// supply a name without a profile, so use that name only as a fallback.
public enum MeterGrouping: String, CaseIterable, Sendable {
    case agent, task, provider, connection

    public func groups(_ runs: [AgentRun]) -> [MeterGroup] {
        let buckets = Dictionary(grouping: runs) { run in
            switch self {
            case .task: return run.taskID?.uuidString ?? "unassigned"
            case .provider: return run.provider.rawValue
            case .agent:
                if let id = run.teamMemberID { return "member:\(id)" }
                fallthrough
            case .connection:
                if let id = run.profileID { return "connection:\(id)" }
                return "worker:\(run.provider.rawValue):\(run.agent)"
            }
        }
        return buckets.map { MeterGroup(id: $0.key, runs: $0.value, summary: MeterSummary($0.value)) }
            .sorted {
                let left = $0.summary.totals, right = $1.summary.totals
                if left.totalTokens != right.totalTokens { return left.totalTokens > right.totalTokens }
                if left.runs != right.runs { return left.runs > right.runs }
                return $0.id < $1.id
            }
    }
}

public struct MeterGroup: Identifiable, Sendable {
    public let id: String
    public let runs: [AgentRun]
    public let summary: MeterSummary
}
