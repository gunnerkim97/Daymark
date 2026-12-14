import Foundation

/// One small routing record per provider session and worker. Only opaque
/// identifiers persist. A closed or deleted run cannot receive more events.
private struct HookCursor: Record {
    static let kind = "agentHookCursor"
    let id: UUID
    let runID: UUID
    let number: Int
    var turn: UUID?
    var timestamp: Double?
    var recentTurns: [UUID] = []
    var tools: [UUID] = []
    var requests: [UUID] = []

    mutating func accept(_ event: AgentHookEvent) -> Bool {
        if let stamp = event.timestamp, stamp != timestamp {
            // Older timestamps are always rejected. Only retain same-instant
            // receipts for Gemini, even during long tool-heavy turns.
            timestamp = stamp
            tools.removeAll()
        }
        if let token = event.turn { turn = token }
        if let receipt = event.receipt {
            if event.usage != nil {
                // Keep every measured attempt for this turn. Stop metering at
                // the bound instead of counting a replay as a new attempt.
                guard requests.count < 4096, !requests.contains(receipt) else { return false }
                requests.append(receipt)
            } else {
                guard !tools.contains(receipt) else { return false }
                tools = Array(tools.suffix(127)) + [receipt]
            }
        }
        if event.status.isTerminal { tools = []; requests = [] }
        return true
    }
}

private struct HookModuleState: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

extension AgentService {
    /// The CLI is an observer. A malformed, repeated, stale, disabled or
    /// unpaired event is a no-op. Hook payloads never select a Daymark task.
    @discardableResult
    public func observe(_ event: AgentHookEvent, taskID: UUID? = nil) throws -> AgentRun? {
        try database.transaction {
            guard try database.all(HookModuleState.self, limit: 1).first?.disabled.contains("agents") != true else {
                return nil
            }
            let previous = try database.get(HookCursor.self, id: event.actor)
            let existing = try previous.flatMap { try database.get(AgentRun.self, id: $0.runID) }
            if let stamp = event.timestamp, let latest = previous?.timestamp,
               stamp < latest || (stamp == latest && event.startsTurn) { return nil }
            if let existing, existing.provider != .external || existing.sequence == Int.max { return nil }

            var cursor: HookCursor
            var run: AgentRun
            if event.startsTurn {
                if let token = event.turn, previous?.turn == token || previous?.recentTurns.contains(token) == true {
                    return nil
                }
                if let existing, !existing.status.isTerminal {
                    // Older Claude clients may omit prompt IDs. Repeated starts
                    // on such clients are indistinguishable within a live turn.
                    guard event.timestamp != nil || event.turn != nil else { return nil }
                    _ = try report(id: existing.id, status: .cancelled, summary: "A new request started",
                                   sequence: existing.sequence + 1)
                }
                guard (previous?.number ?? 0) < Int.max else { return nil }
                let number = (previous?.number ?? 0) + 1
                let code = event.actor.uuidString.prefix(4)
                let title = event.worker ? "Worker \(code)" : "Request \(number) in session \(code)"
                run = try beginExternal(title: title, agent: event.provider.label,
                                        taskID: taskID, model: event.model ?? "")
                cursor = HookCursor(id: event.actor, runID: run.id, number: number)
                if let previous, let token = previous.turn {
                    cursor.recentTurns = Array(previous.recentTurns.suffix(127)) + [token]
                }
            } else {
                guard let previous, let existing, !existing.status.isTerminal,
                      taskID == nil || taskID == existing.taskID else { return nil }
                if let expected = previous.turn, let actual = event.turn, expected != actual { return nil }
                if let token = event.turn, previous.recentTurns.contains(token) { return nil }
                run = existing
                cursor = previous
            }
            guard cursor.accept(event) else { return nil }
            if let model = event.model, run.model != model, run.model != "Multiple models" {
                run.model = run.model.isEmpty ? model : "Multiple models"
                try database.save(run)
            }
            if previous != cursor { try database.save(cursor) }
            let usage = try event.usage.map { try run.usage.addingHookMeasurement($0) }
            guard usage != nil || event.status != run.status || event.summary != run.summary else { return nil }
            return try report(id: run.id, status: event.status, summary: event.summary,
                              sequence: run.sequence + 1, usage: usage)
        }
    }
}

private extension AgentUsage {
    func addingHookMeasurement(_ other: AgentUsage) throws -> AgentUsage {
        try validate()
        try other.validate()
        guard let inputTokens, let outputTokens else { return other }
        func sum(_ left: Int?, _ right: Int?) -> Int? {
            guard let left, let right else { return nil }
            return left + right
        }
        return AgentUsage(inputTokens: inputTokens + (other.inputTokens ?? 0),
                          outputTokens: outputTokens + (other.outputTokens ?? 0),
                          cachedInputTokens: sum(cachedInputTokens, other.cachedInputTokens),
                          cacheWriteTokens: sum(cacheWriteTokens, other.cacheWriteTokens))
    }
}
