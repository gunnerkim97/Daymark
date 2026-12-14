import Foundation

/// A server exposes a fixed command set for its lifetime. A preset narrows the
/// grant. Grants never widen a preset to include an unrelated tool.
public enum MCPPreset: String, CaseIterable, Codable, Sendable {
    case planner, research, monitor, memory, all

    fileprivate func permits(_ tool: MCPTool, grant: MCPGrant) -> Bool {
        // Existing --propose clients have authorized ordinary task,
        // project and note drafts only. A memory-only preset explicitly
        // adds the two memory handoff tools without granting any edits.
        if self == .all, grant == .propose, tool.access == .proposal,
           tool.name.hasPrefix("daymark_memory_") { return false }
        guard self != .all else { return true }
        if self != .memory && grant != .read && (tool.name == "daymark_proposal_preview" || tool.name == "daymark_proposal_submit") {
            return true
        }
        switch self {
        case .memory: return tool.name.hasPrefix("daymark_memory_")
        case .planner: return Self.planning.contains(tool.name)
        case .research: return Self.researching.contains(tool.name)
        case .monitor:
            return Self.monitoring.contains(tool.name) || (grant == .models && Self.summarizing.contains(tool.name))
        case .all: return true
        }
    }

    private static let planning: Set<String> = [
        "daymark_task_list", "daymark_task_show", "daymark_project_list", "daymark_project_summary",
        "daymark_plan_day", "daymark_plan_capacity", "daymark_plan_fit", "daymark_plan_options",
        "daymark_plan_forecast", "daymark_plan_preview", "daymark_replan_preview", "daymark_path_show",
        "daymark_plan_place", "daymark_plan_reserve", "daymark_plan_apply", "daymark_replan_apply",
        "daymark_task_add", "daymark_task_update", "daymark_task_complete", "daymark_task_reopen", "daymark_task_step"
    ]
    private static let researching: Set<String> = [
        "daymark_note_list", "daymark_note_show", "daymark_graph_context", "daymark_graph_recall",
        "daymark_graph_passage", "daymark_graph_related", "daymark_graph_path", "daymark_graph_cluster",
        "daymark_research_list", "daymark_research_show", "daymark_research_citations",
        "daymark_note_add", "daymark_note_update", "daymark_research_add", "daymark_research_attach",
        "daymark_research_review", "daymark_research_highlight", "daymark_research_answer"
    ]
    private static let monitoring: Set<String> = [
        "daymark_worker_list", "daymark_agent_team", "daymark_agent_list", "daymark_agent_thread",
        "daymark_connection_history", "daymark_connection_models", "daymark_connection_attempts",
        "daymark_usage_report", "daymark_agent_begin", "daymark_agent_report"
    ]
    // Summary previews can include prompt and answer excerpts. Keep them and
    // profile destinations out of a routine progress monitor.
    private static let summarizing: Set<String> = [
        "daymark_worker_preview", "daymark_agent_profiles", "daymark_worker_summarize"
    ]
}

public enum MCPGrant: String, Codable, Sendable {
    case read, propose, write, models

    fileprivate func permits(_ access: MCPTool.Access) -> Bool {
        switch access {
        case .read: return true
        case .proposal: return self != .read
        case .write: return self == .write || self == .models
        case .model: return self == .models
        }
    }

    public var flags: [String] {
        switch self {
        case .read: return []
        case .propose: return ["--propose"]
        case .write: return ["--write"]
        case .models: return ["--write", "--allow-models"]
        }
    }
}

/// A projection of the CLI declarations. Never includes schemas, arguments,
/// sample records, credentials, or user data.
public struct MCPTool: Codable, Equatable, Identifiable, Sendable {
    public enum Access: String, Codable, Sendable { case read, proposal, write, model }
    public var id: String { name }
    public let name: String
    public let description: String
    public let access: Access

    public init(name: String, description: String, access: Access) {
        self.name = name
        self.description = description
        self.access = access
    }
}

/// Both the native configuration sheet and the protocol server use this
/// projection. The same catalog controls discovery and execution.
public struct MCPToolCatalog: Codable, Equatable, Sendable {
    public let preset: MCPPreset
    public let grant: MCPGrant
    public let tools: [MCPTool]
    public let customized: Bool

    public init(_ declared: [MCPTool], preset: MCPPreset, grant: MCPGrant) {
        self.customized = false
        self.preset = preset
        self.grant = grant
        self.tools = declared.filter { grant.permits($0.access) && preset.permits($0, grant: grant) }
            .sorted { $0.name < $1.name }
    }

    private init(filtered: [MCPTool], from available: Self) {
        customized = true
        preset = available.preset
        grant = available.grant
        tools = filtered
    }

    public func selecting(_ names: Set<String>, excluding: Bool = false) throws -> Self {
        let permitted = Set(tools.map(\.name))
        guard !names.isEmpty, names.isSubset(of: permitted) else {
            throw DaymarkError("Choose exact names from --list-tools with this preset and access level.")
        }
        let result = tools.filter { names.contains($0.name) != excluding }
        guard !result.isEmpty else { throw DaymarkError("Select at least one tool.") }
        return Self(filtered: result, from: self)
    }

    /// Preserve the original server key so a narrower configuration replaces
    /// the old entry. A second server entry could leave broad access in place.
    public func configuration(executable: String, selected: Set<String>) throws -> String {
        let actual = try selecting(selected)
        // A custom set with only read tools should not grant direct writes.
        // Check the preset too, since a focused proposal preview needs --propose.
        let levels: [MCPGrant] = [.read, .propose, .write, .models]
        let minimum = levels.first { level in
            actual.tools.allSatisfy { level.permits($0.access) && preset.permits($0, grant: level) }
        } ?? grant
        var args = ["mcp"]
        if preset != .all { args += ["--preset", preset.rawValue] }
        args += minimum.flags
        if customized || actual.tools.count != tools.count || minimum != grant {
            args += ["--tools", actual.tools.map(\.name).joined(separator: ",")]
        }
        func literal(_ value: String) throws -> String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            return try String(decoding: encoder.encode(value), as: UTF8.self)
        }
        let path = try literal(executable)
        let list = try args.map(literal).joined(separator: ", ")
        return """
        {
          "mcpServers": {
            "daymark": {
              "command": \(path),
              "args": [\(list)]
            }
          }
        }
        """
    }
}
