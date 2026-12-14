import Foundation

/// Input includes cache reads and writes. Reasoning tokens are already part of output.
public struct AgentUsage: Codable, Equatable, Sendable {
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var cachedInputTokens: Int?
    public var cacheWriteTokens: Int?
    public var estimatedCostUSD: Double?

    public init(inputTokens: Int? = nil, outputTokens: Int? = nil, cachedInputTokens: Int? = nil,
                cacheWriteTokens: Int? = nil, estimatedCostUSD: Double? = nil) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cachedInputTokens = cachedInputTokens
        self.cacheWriteTokens = cacheWriteTokens
        self.estimatedCostUSD = estimatedCostUSD
    }

    public var totalTokens: Int? {
        guard let inputTokens, let outputTokens else { return nil }
        let (total, overflow) = inputTokens.addingReportingOverflow(outputTokens)
        return overflow ? nil : total
    }

    func validate() throws {
        for value in [inputTokens, outputTokens, cachedInputTokens, cacheWriteTokens].compactMap({ $0 }) {
            guard (0...1_000_000_000_000).contains(value) else { throw DaymarkError("Token counts are out of range.") }
        }
        if let inputTokens, (cachedInputTokens ?? 0) + (cacheWriteTokens ?? 0) > inputTokens {
            throw DaymarkError("Cache counts exceed the total input.")
        }
        if let cost = estimatedCostUSD, !cost.isFinite || cost < 0 || cost > 1_000_000_000 {
            throw DaymarkError("The estimated cost is out of range.")
        }
    }

    func priced(using profile: AgentProfile) -> AgentUsage {
        guard estimatedCostUSD == nil,
              let inputTokens, let outputTokens, let input = profile.inputPrice, let output = profile.outputPrice else {
            return self
        }
        var result = self
        let cached = min(cachedInputTokens ?? 0, inputTokens)
        let inCost = Double(inputTokens - cached) * input + Double(cached) * (profile.cachedPrice ?? input)
        result.estimatedCostUSD = (inCost + Double(outputTokens) * output) / 1_000_000
        return result
    }
}

public struct AgentUsageTotals: Codable, Equatable, Sendable {
    public var runs = 0
    public var completed = 0
    public var failed = 0
    public var cancelled = 0
    public var metered = 0
    public var priced = 0
    public var inputTokens = 0
    public var outputTokens = 0
    public var cachedInputTokens = 0
    public var estimatedCostUSD = 0.0
    public var totalTokens: Int { inputTokens + outputTokens }

    init(_ rows: [AgentRun]) {
        for row in rows {
            runs += 1
            if row.status == .completed { completed += 1 }
            if row.status == .failed { failed += 1 }
            if row.status == .cancelled { cancelled += 1 }
            guard (try? row.usage.validate()) != nil else { continue }
            if let cost = row.usage.estimatedCostUSD {
                priced += 1
                estimatedCostUSD += cost
            }
            if let input = row.usage.inputTokens, let output = row.usage.outputTokens {
                metered += 1
                inputTokens += input
                outputTokens += output
                cachedInputTokens += row.usage.cachedInputTokens ?? 0
            }
        }
    }
}

public struct AgentUsageReport: Codable, Equatable, Sendable {
    public let totals: AgentUsageTotals
    public let byProvider: [String: AgentUsageTotals]
    public let byConnection: [String: AgentUsageTotals]
    public let byModel: [String: AgentUsageTotals]
    public let byTask: [String: AgentUsageTotals]
    public let byDay: [String: AgentUsageTotals]

    public init(runs: [AgentRun], calendar: Calendar = .current) {
        totals = AgentUsageTotals(runs)
        byProvider = Dictionary(grouping: runs, by: { $0.provider.rawValue }).mapValues(AgentUsageTotals.init)
        byModel = Dictionary(grouping: runs) { $0.model.isEmpty ? "Unspecified" : $0.model }.mapValues(AgentUsageTotals.init)
        byConnection = Dictionary(grouping: runs) { $0.agent }.mapValues(AgentUsageTotals.init)
        byTask = Dictionary(grouping: runs, by: {
            $0.taskID?.uuidString ?? "unassigned"
        }).mapValues(AgentUsageTotals.init)
        byDay = Dictionary(grouping: runs, by: { Self.dayKey($0.createdAt, calendar: calendar) }).mapValues(AgentUsageTotals.init)
    }

    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
