import Foundation

/// A projection of locally recorded attempts. Providers may return a model
/// different from the requested alias, and failures may keep the alias.
/// Measure outcomes at the connection level, timings per completed model.
public struct ConnectionReport: Sendable {
    public enum Period: String, CaseIterable, Sendable {
        case week = "7d", month = "30d", all
        func interval(now: Date, calendar: Calendar) -> Range<Date>? {
            switch self {
            case .week: MeterWindow.week.interval(endingOn: now, calendar: calendar)
            case .month: MeterWindow.month.interval(endingOn: now, calendar: calendar)
            case .all: nil
            }
        }
    }

    public enum Length: String, CaseIterable, Sendable {
        case all, under500, from500, from2000
        public func includes(_ outputTokens: Int?) -> Bool {
            switch self {
            case .all: true
            case .under500: outputTokens.map { (0..<500).contains($0) } ?? false
            case .from500: outputTokens.map { (500..<2000).contains($0) } ?? false
            case .from2000: outputTokens.map { $0 >= 2000 } ?? false
            }
        }
    }

    public enum Filter: String, CaseIterable, Sendable {
        case all, completed, failed, cancelled, active, timed
    }

    /// Deliberately carries no prompt, result, failure description, endpoint,
    /// account settings, or linked task and note identifiers.
    public struct Attempt: Identifiable, Sendable {
        public let id: UUID
        public let role: AgentRole
        public let model: String
        public let status: AgentStatus
        public let createdAt: Date
        public let finishedAt: Date?
        public let seconds: Double?
        public let outputTokens: Int?
        public let sampled: Bool

        fileprivate init(_ run: AgentRun, length: Length) {
            id = run.id
            role = run.role
            model = run.model
            status = run.status
            createdAt = run.createdAt
            finishedAt = run.finishedAt
            if run.status == .completed, let start = run.startedAt, let end = run.finishedAt,
               start <= end, end.timeIntervalSince(start).isFinite {
                seconds = end.timeIntervalSince(start)
            } else {
                seconds = nil
            }
            outputTokens = MeterReport.measurements(of: run).outputTokens
            sampled = seconds != nil && length.includes(outputTokens)
        }

        public func matches(_ filter: Filter) -> Bool {
            switch filter {
            case .all: true
            case .completed: status == .completed
            case .failed: status == .failed
            case .cancelled: status == .cancelled
            case .active: !status.isTerminal
            case .timed: sampled
            }
        }
    }

    public struct Timing: Identifiable, Sendable {
        public let id: String
        public let completed: Int
        public let timed: Int
        public let sampled: Int
        public let reportingOutput: Int
        public let medianSeconds: Double?
        public let medianOutputTokens: Double?
        public let recentSampleID: UUID?

        fileprivate init(model: String, attempts: [Attempt]) {
            id = model
            completed = attempts.count
            timed = attempts.filter { $0.seconds != nil }.count
            let sample = attempts.filter(\.sampled)
            sampled = sample.count
            let outputs = sample.compactMap(\.outputTokens).map { Double($0) }
            reportingOutput = outputs.count
            medianSeconds = Self.median(sample.compactMap(\.seconds))
            medianOutputTokens = Self.median(outputs)
            recentSampleID = sample.first?.id
        }

        private static func median(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            let sorted = values.sorted()
            let i = values.count / 2
            if !values.count.isMultiple(of: 2) { return sorted[i] }
            return sorted[i - 1] / 2 + sorted[i] / 2
        }
    }

    public struct Group: Identifiable, Sendable {
        public let id: UUID
        public let name: String
        public let provider: AgentProvider
        public let isSaved: Bool
        public let attempts: [Attempt]
        public let models: [Timing]
        public let completed: Int
        public let failed: Int
        public let cancelled: Int
        public let active: Int
        public let latestFailure: Attempt?
        public let sampled: Int
        public var resolved: Int { completed + failed }
        public var completionRate: Double? { resolved > 0 ? Double(completed) / Double(resolved) : nil }

        fileprivate init?(id: UUID, saved: AgentProfile?, runs: [AgentRun], length: Length) {
            let ordered = runs.sorted {
                if $0.createdAt == $1.createdAt { return $0.id.uuidString < $1.id.uuidString }
                return $0.createdAt > $1.createdAt
            }
            guard let newest = ordered.first else { return nil }
            self.id = id
            name = saved?.name ?? newest.agent
            provider = newest.provider
            isSaved = saved != nil
            attempts = ordered.map { Attempt($0, length: length) }
            let successes = attempts.filter { $0.status == .completed }
            let failures = attempts.filter { $0.status == .failed }
            completed = successes.count
            failed = failures.count
            latestFailure = failures.max { ($0.finishedAt ?? $0.createdAt) < ($1.finishedAt ?? $1.createdAt) }
            cancelled = attempts.filter { $0.status == .cancelled }.count
            active = attempts.count - completed - failed - cancelled
            sampled = successes.filter(\.sampled).count
            let buckets = Dictionary(grouping: successes, by: \.model)
            var seen = Set<String>()
            models = successes.compactMap { row in
                guard seen.insert(row.model).inserted, let matches = buckets[row.model] else { return nil }
                return Timing(model: row.model, attempts: matches)
            }
        }

        public func count(_ filter: Filter) -> Int {
            switch filter {
            case .all: attempts.count
            case .completed: completed
            case .failed: failed
            case .cancelled: cancelled
            case .active: active
            case .timed: sampled
            }
        }
    }

    public let groups: [Group]
    public let interval: Range<Date>?
    public let longestMedian: Double
    public let attempts: Int
    public let sampled: Int

    public init(runs: [AgentRun], profiles: [AgentProfile], period: Period = .month, role: AgentRole? = nil,
                length: Length = .all, taskID: UUID? = nil, now: Date = Date(), calendar: Calendar = .current) {
        let dates = period.interval(now: now, calendar: calendar)
        interval = dates
        let saved = Dictionary(profiles.map { ($0.id, $0) }, uniquingKeysWith: { current, _ in current })
        var buckets = [UUID: [AgentRun]]()
        for run in runs {
            guard run.provider != .external, let id = run.profileID,
                  dates?.contains(run.createdAt) ?? true,
                  role == nil || role == run.role, taskID == nil || taskID == run.taskID else { continue }
            buckets[id, default: []].append(run)
        }
        groups = buckets.compactMap { Group(id: $0.key, saved: saved[$0.key], runs: $0.value, length: length) }
            .sorted {
                let left = $0.attempts.first?.createdAt ?? .distantPast
                let right = $1.attempts.first?.createdAt ?? .distantPast
                return left == right ? $0.id.uuidString < $1.id.uuidString : left > right
            }
        longestMedian = groups.flatMap(\.models).compactMap(\.medianSeconds).max() ?? 0
        attempts = groups.reduce(0) { $0 + $1.attempts.count }
        sampled = groups.reduce(0) { $0 + $1.sampled }
    }
}
