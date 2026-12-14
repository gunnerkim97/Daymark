import DaymarkCore
import Foundation

extension Command {
    /// CLI-only commands cannot enter a catalog, even under --allow-models.
    var mcpTool: MCPTool? {
        let level: MCPTool.Access
        switch access {
        case .read: level = .read
        case .proposal: level = .proposal
        case .write: level = .write
        case .model: level = .model
        case .cliOnly: return nil
        }
        return MCPTool(name: toolName, description: summary, access: level)
    }
}

struct MCPOptions {
    let listOnly: Bool
    let compact: Bool
    let catalog: MCPToolCatalog
    let tools: [Command]

    init(_ flags: ArraySlice<String>, commands: [Command]) throws {
        var remaining = flags
        var seen = Set<String>()
        var preset: MCPPreset = .all
        var names: Set<String>?
        while let flag = remaining.popFirst() {
            guard seen.insert(flag).inserted else { throw DaymarkError("Use each MCP flag once.") }
            switch flag {
            case "--write", "--propose", "--allow-models", "--list-tools", "--compact": break
            case "--preset":
                guard let value = remaining.popFirst(), let choice = MCPPreset(rawValue: value) else {
                    throw DaymarkError("Choose --preset planner, research, monitor, memory or all.")
                }
                preset = choice
            case "--tools", "--exclude":
                guard names == nil, let value = remaining.popFirst(), !value.isEmpty else {
                    throw DaymarkError("Choose --tools or --exclude with comma-separated tool names.")
                }
                let values = value.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                let unique = Set(values)
                guard !unique.contains(""), unique.count == values.count else {
                    throw DaymarkError("Specify distinct, nonempty tool names.")
                }
                names = unique
            default: throw DaymarkError("Unknown MCP flag. Run daymarkctl mcp --help.")
            }
        }
        let write = seen.contains("--write"), propose = seen.contains("--propose")
        let models = seen.contains("--allow-models")
        guard !(propose && write) else { throw DaymarkError("Choose either --propose or --write.") }
        guard !models || write else { throw DaymarkError("Model calls create run records. Include --write with --allow-models.") }
        let grant: MCPGrant = models ? .models : write ? .write : propose ? .propose : .read
        let declared = commands.compactMap(\.mcpTool)
        let available = MCPToolCatalog(declared, preset: preset, grant: grant)
        let chosen = try names.map { try available.selecting($0, excluding: seen.contains("--exclude")) } ?? available
        let permitted = Set(chosen.tools.map(\.name))
        let enabled = commands.filter { permitted.contains($0.toolName) }.sorted { $0.toolName < $1.toolName }
        guard !enabled.isEmpty, permitted.count == chosen.tools.count, enabled.count == permitted.count else {
            throw DaymarkError("The MCP tool catalog is empty or has conflicting names.")
        }
        self.compact = seen.contains("--compact")
        if compact {
            guard grant == .read, enabled.allSatisfy({ $0.access == .read }),
                  preset != .all || seen.contains("--tools") else {
                throw DaymarkError("Compact access requires a focused read-only preset or an exact --tools list.")
            }
        }
        self.tools = enabled
        self.catalog = chosen
        self.listOnly = seen.contains("--list-tools")
    }
}
