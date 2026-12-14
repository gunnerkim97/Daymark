import DaymarkCore
import Foundation

extension Command {
    static var agents: [Command] {
        let request: [Field] = [
            Field("prompt", "Request for the chosen connection.", required: true), .task,
            Field("parent", "Follow up on a run UUID and include up to four earlier prompts and answers."),
            Field("historyLimit", "How many recent exchanges from this branch to include. Requires parent and respects earlier exclusions.",
                  .integer, bounds: 1...4),
            Field("noteIDs", "Up to six distinct note UUIDs. Only supply explicitly approved context.", .array),
            Field("role", "How the agent should approach the task.", options: AgentRole.allCases.map(\.rawValue)),
            Field("memory", "Include a project briefing. Requires a task, an approved profile, Memory tool access and a preview digest for sending.", .boolean)
        ]
        let scope = [Field.task, Field("member", "Team member UUID."), Field("batch", "Team assignment UUID."), Field("provider", "Provider identifier.", options: AgentProvider.allCases.map(\.rawValue)),
                     Field("model", "Exact model ID.")]
        let counts = ["inputTokens", "outputTokens", "cachedInputTokens", "cacheWriteTokens"].map {
            Field($0, "Cumulative count for the whole run.", .integer, bounds: 0...1_000_000_000_000)
        }
        return [
            Command("agent team", "List team members, roles, profiles and summary preferences.", .read, Field.paging),
            Command("agent profiles", "List saved connection IDs, providers, models and destination hosts."),
            Command("agent connect", "Add a local model server or installed coding CLI connection.", .cliOnly, [
                Field("provider", "Use the app for API keys and cloud connections.", required: true,
                      options: AgentProvider.allCases.filter { $0.isLocal || $0.isCLI }.map(\.rawValue)),
                Field("name", "Connection name."), Field("model", "Exact model ID. Optional for a coding CLI."),
                Field("endpoint", "Local loopback API base URL, including its API path.")
            ]),
            Command("agent list", "Monitor agent summaries, statuses and usage, optionally by task.", .read,
                    scope + [Field("status", "Run state.", options: AgentStatus.allCases.map(\.rawValue))] + Field.paging),
            Command("agent thread", "Read one linked conversation in branch order. Includes worker summaries and follow-up context IDs. No full messages.",
                    .read, [.id] + Field.paging),
            Command("agent show", "Read one run, including its prompt, answer and metering.", .read, [.id]),
            Command("agent begin", "Start tracking an external agent. Does not call a model.", .write,
                    [.title, Field("agent", "Agent name.", required: true), .task, Field("model", "External model ID."),
                     Field("questions", "Opt in to local questions through the CLI. Does not forward messages.", .boolean)]),
            Command("agent report", "Update an external run with a short summary and optional cumulative usage.", .write, [
                .id, Field("sequence", "Monotonically increasing number.", .integer, required: true, bounds: 1...9_007_199_254_740_991),
                Field("status", "Current state.", required: true, options: AgentStatus.allCases.filter { $0 != .queued && $0 != .awaitingWorker }.map(\.rawValue)),
                Field("summary", "One plain sentence about the latest action.", required: true),
                Field("output", "Full result, separate from the summary."),
                Field("estimatedCostUSD", "Cumulative cost estimate in US dollars.", .number)
            ] + counts),
            Command("agent cancel", "Request cancellation. For external agents this stops tracking only.", .write, [.id]),
            Command("agent preview", "Show the exact message with selected context and optional approved project memory.", .read,
                    request + [Field("profile", "Include a connection to get a digest for agent run.")]),
            Command("agent run", "Call an approved model connection. Prompt and supplied context leave Daymark. May incur charges.",
                    .model, request + [Field("profile", "Saved agent profile UUID.", required: true),
                                       Field("digest", "If provided, require an unchanged preview with this connection.")]),
            Command("usage report", "Aggregate measured tokens and estimated costs by provider, model, day and task.", .read,
                    scope + [Field("days", "Limit to this many calendar days through today.", .integer, bounds: 1...3660)])
        ]
    }
}

extension DaymarkAPI {
    func agentData(_ run: AgentRun, full: Bool = false) throws -> Object {
        var result = try Wire.object(run)
        result["fingerprint"] = nil
        result["ownerProcessID"] = nil
        result["pendingMemory"] = nil
        result["memoryReceiptID"] = nil
        if let receipt = run.comparison {
            result["comparison"] = try comparisonData(receipt, prompt: full ? run.prompt : nil)
        }
        if !full { result["prompt"] = nil; result["output"] = nil; result["activity"] = nil }
        return result
    }

    private func profileData(_ profile: AgentProfile) -> Object {
        ["id": profile.id.uuidString, "name": profile.name, "provider": profile.provider.rawValue,
         "model": profile.model, "destination": profile.destination, "local": profile.provider.isLocal,
         "codingCLI": profile.provider.isCLI]
    }

    func agent(_ name: String, _ p: Parameters) async throws -> Object {
        let service = AgentService(database: db)
        switch name {
        case "agent team":
            return try p.page(db.all(TeamMember.self)) { member in
                ["id": member.id.uuidString, "name": member.name, "role": member.role.rawValue,
                 "profile": member.profileID.uuidString, "summary": member.summary.rawValue] as Object
            }
        case "agent profiles":
            return ["items": try db.all(AgentProfile.self).map(profileData)]
        case "agent connect":
            guard let provider = AgentProvider(rawValue: p.string("provider")), provider.isCLI || provider.isLocal else {
                throw DaymarkError("Use Daymark’s Connections to set up remote endpoints or API keys.")
            }
            if provider.isCLI && p.has("endpoint") { throw DaymarkError("Coding CLIs do not use an endpoint.") }
            let profile = AgentProfile(name: p.values["name"] as? String, provider: provider, model: p.string("model"),
                                       endpoint: p.values["endpoint"] as? String)
            return try profileData(service.saveProfile(profile))
        case "agent list", "usage report":
            let task = try p.optionalID("task")
            let member = try p.optionalID("member")
            let batch = try p.optionalID("batch")
            let first = p.has("days") ? Planner().addingDays(1 - p.integer("days"), to: Date()) : .distantPast
            let runs = try db.all(AgentRun.self).filter { run in
                run.createdAt >= first && (task == nil || task == run.taskID) &&
                (member == nil || member == run.teamMemberID) && (batch == nil || batch == run.teamBatchID) &&
                (!p.has("model") || run.model == p.string("model")) &&
                (!p.has("provider") || run.provider.rawValue == p.string("provider")) &&
                (!p.has("status") || run.status.rawValue == p.string("status"))
            }
            if name == "usage report" { return try Wire.object(AgentUsageReport(runs: runs)) }
            return try p.page(runs) { try agentData($0) }
        case "agent thread":
            let selected = try p.id()
            guard let thread = try AgentThread(runs: db.all(AgentRun.self), containing: selected) else {
                throw DaymarkError("No run with that UUID.")
            }
            var result = try p.page(thread.turns) { turn in
                var row = try agentData(turn.run)
                row["number"] = turn.number
                row["parentNumber"] = turn.parentNumber
                row["depth"] = turn.depth
                row["childCount"] = turn.childCount
                return row
            }
            result["rootID"] = thread.rootID.uuidString
            result["selectedID"] = selected.uuidString
            result["branches"] = thread.branchCount
            result["gap"] = thread.gap?.rawValue
            // Only explicit ancestors of the selected answer may be shared in
            // another request. Peers on other branches are navigation only.
            if thread.gap != .cycle, let context = try? AgentThreadContext(endingAt: selected, lookup: { thread.turn($0)?.run }) {
                result["followUpIDs"] = context.runs.map { $0.id.uuidString }
                result["historyBoundary"] = context.boundary.rawValue
            }
            return result
        case "agent show": return try agentData(fetch(AgentRun.self, p.id()), full: true)
        case "agent cancel": return try agentData(service.cancel(p.id()))
        case "agent begin":
            return try agentData(service.beginExternal(title: p.string("title"), agent: p.string("agent"),
                                                       taskID: p.optionalID("task"), model: p.string("model"),
                                                       acceptsQuestions: p.flag("questions")))
        case "agent report":
            guard let status = AgentStatus(rawValue: p.string("status")) else { throw DaymarkError("Unknown agent status.") }
            return try db.transaction {
                let id = try p.id()
                var usage = try fetch(AgentRun.self, id).usage
                if p.has("inputTokens") { usage.inputTokens = p.integer("inputTokens") }
                if p.has("outputTokens") { usage.outputTokens = p.integer("outputTokens") }
                if p.has("cachedInputTokens") { usage.cachedInputTokens = p.integer("cachedInputTokens") }
                if p.has("cacheWriteTokens") { usage.cacheWriteTokens = p.integer("cacheWriteTokens") }
                if p.has("estimatedCostUSD") { usage.estimatedCostUSD = p.values["estimatedCostUSD"] as? Double }
                let run = try service.report(id: id, status: status, summary: p.string("summary"), sequence: p.integer("sequence"),
                                             output: p.values["output"] as? String, usage: usage)
                return try agentData(run)
            }
        case "agent preview", "agent run":
            let request = try AgentRequest(prompt: p.string("prompt"), profileID: p.optionalID("profile"),
                                           role: AgentRole(rawValue: p.string("role")) ?? .assistant,
                                           taskID: p.optionalID("task"), noteIDs: p.ids("noteIDs"),
                                           parentRunID: p.optionalID("parent"),
                                           historyLimit: p.has("historyLimit") ? p.integer("historyLimit") : nil)
            if name == "agent run", p.flag("memory"), !p.has("digest") {
                throw DaymarkError("Preview this request with memory first, then supply its digest to send it.")
            }
            let session = p.flag("memory") ? try await service.sessionReview(request, fromTools: true) : nil
            if name == "agent preview" { return try agentPreview(request, service: service, session: session) }
            let run: AgentRun
            if p.has("digest") {
                let (review, expected) = try reviewedMessage(request, service: service, session: session)
                guard expected == p.string("digest") else {
                    throw DaymarkError("The request or connection changed. Preview it again before sending.")
                }
                run = try await service.execute(service.prepare(request, reviewed: review).id)
            } else {
                run = try await service.run(request)
            }
            guard run.status == .completed else {
                throw DaymarkError("Run \(run.id.uuidString) \(run.status.rawValue). \(run.summary)")
            }
            var data = try agentData(run, full: true)
            if session != nil { data["memoryReceiptID"] = run.memoryReceiptID?.uuidString }
            return data
        default: throw DaymarkError("Unknown agent action.")
        }
    }
}
