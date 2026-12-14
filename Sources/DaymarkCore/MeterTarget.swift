import Foundation

/// One optional personal goal per connection UUID. Changing a display name
/// neither splits history nor transfers a goal to a different connection.
public struct MeterTarget: Record {
    public static let kind = "meterTarget"
    public let id: UUID
    public let window: MeterWindow
    public let metric: MeterMetric
    public let limit: Double

    public init(profileID: UUID, window: MeterWindow, metric: MeterMetric, limit: Double) throws {
        id = profileID
        self.window = window
        self.metric = metric
        self.limit = limit
        try validate()
    }

    private func validate() throws {
        guard limit.isFinite, limit > 0, limit <= 1_000_000_000_000 else {
            throw DaymarkError("Enter a positive target of up to one trillion.")
        }
        if metric == .estimatedUSD {
            guard limit >= 0.0001 else { throw DaymarkError("Enter at least 0.0001 USD.") }
        } else if limit.rounded() != limit {
            throw DaymarkError("Enter a whole number for runs or tokens.")
        }
    }

    public func save(in db: Database, replacing original: MeterTarget?) throws {
        try validate()
        try db.transaction {
            guard try db.get(AgentProfile.self, id: id) != nil else {
                throw DaymarkError("The connection was removed. Choose another connection.")
            }
            guard try db.get(Self.self, id: id) == original else {
                throw DaymarkError("This target changed. Reopen it to review the new value.")
            }
            try db.save(self)
        }
    }

    public func remove(from db: Database) throws {
        try db.transaction {
            guard try db.get(Self.self, id: id) == self else {
                throw DaymarkError("This target changed. Review it before removing it.")
            }
            try db.delete(Self.self, id: id)
        }
    }

    public func progress(in runs: [AgentRun], now: Date, calendar: Calendar = .current) -> MeterProgress {
        let interval = window.interval(endingOn: now, calendar: calendar)
        let summary = MeterSummary(runs.filter { $0.profileID == id && interval.contains($0.createdAt) })
        return MeterProgress(limit: limit, value: summary.value(metric),
                             reported: summary.reporting(metric), runs: summary.totals.runs)
    }
}

public struct MeterProgress: Sendable {
    public let limit: Double
    public let value: Double?
    public let reported: Int
    public let runs: Int
    public var incomplete: Bool { reported < runs }
    public var fraction: Double? {
        guard let value, limit > 0 else { return nil }
        // Suppress roundoff at the exact target when adding fractional USD.
        return abs(value - limit) <= max(value.ulp, limit.ulp) * Double(max(1, reported)) ? 1 : value / limit
    }
}
