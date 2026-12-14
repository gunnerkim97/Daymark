import CryptoKit
import Foundation

/// Projection of a local CLI's hook. Free text (including prompts, paths,
/// input and results) never becomes a title, summary, identifier or log.
public struct AgentHookEvent: Sendable {
    public static let byteLimit = 2 * 1024 * 1024
    public let provider: AgentHookProvider
    public let status: AgentStatus
    public let summary: String
    public let model: String?
    public let usage: AgentUsage?
    let actor: UUID
    let turn: UUID?
    let timestamp: Double?
    let receipt: UUID?
    let startsTurn: Bool
    let worker: Bool

    public init?(provider: AgentHookProvider, data: Data) {
        guard data.count <= Self.byteLimit,
              let event = try? JSONDecoder().decode(HookInput.self, from: data),
              provider.events.contains(event.hook_event_name), Self.validID(event.session_id),
              !event.launchedByDaymark else { return nil }
        let name = event.hook_event_name
        let subagent = provider != .geminiCLI ? event.agent_id : nil
        if let subagent, !Self.validID(subagent) { return nil }
        if name.hasPrefix("Subagent") && subagent == nil { return nil }
        self.provider = provider
        worker = subagent != nil
        let actor = Self.key([provider.rawValue, event.session_id, subagent ?? ""])
        self.actor = actor
        startsTurn = ["BeforeAgent", "UserPromptSubmit", "SubagentStart"].contains(name)

        // A subagent is identified by its own ID, even when its parent's
        // turn differs from the ID reported by the worker's model calls.
        if provider == .geminiCLI {
            guard let value = event.timestamp, let instant = Self.instant(value) else { return nil }
            timestamp = instant
            turn = nil
        } else {
            let token = provider == .codex ? event.turn_id : event.prompt_id
            if let token, !Self.validID(token) { return nil }
            if provider == .codex && token == nil && !worker && name != "SessionEnd" { return nil }
            turn = worker ? actor : token.map { Self.key([actor.uuidString, $0]) }
            timestamp = nil
        }
        model = Self.knownModel(provider == .geminiCLI ? event.llm_request?.model : event.model, provider)

        var receipt: UUID?
        var usage: AgentUsage?
        if name == "PostModelRequest" {
            if let request = event.request_id, Self.validID(request),
               let attempt = event.attempt_number, attempt > 0 {
                receipt = Self.key([name, request, String(attempt)])
            } else if let response = event.response_id, Self.validID(response) {
                receipt = Self.key([name, response])
            }
            // Hooks can be replayed. Never count an attempt we can't identify.
            if receipt != nil { usage = event.token_usage?.measurement }
        } else if let tool = event.tool_use_id, Self.validID(tool) {
            receipt = Self.key([name, tool])
        }

        let description: (AgentStatus, String)
        switch name {
        case "BeforeAgent", "UserPromptSubmit": description = (.running, "Reviewing the request")
        case "SubagentStart": description = (.running, "Reviewing the assignment")
        case "BeforeModel", "PreModelRequest": description = (.running, "Waiting for a model response")
        case "PostModelRequest":
            switch event.status {
            case "completed": description = (.running, "Received a model response")
            case "failed": description = (.running, "A model request failed")
            case "cancelled": description = (.running, "A model request was cancelled")
            default: return nil
            }
        case "BeforeTool", "PreToolUse": description = (.running, Self.toolSummary(event.tool_name))
        case "PostToolUse": description = (.running, "Reviewing the tool result")
        case "PostToolUseFailure": description = (.running, "A tool reported an error")
        case "PermissionRequest", "Notification":
            guard name != "Notification" || event.notification_type == "ToolPermission" else { return nil }
            description = (.blocked, "Check \(provider.label) for a permission request")
        case "AfterAgent", "Stop": description = (.completed, "Finished responding")
        case "SubagentStop": description = (.completed, "Finished the assignment")
        case "StopFailure": description = (.failed, "The session reported an error")
        case "Interrupt": description = (.cancelled, "Interrupted in \(provider.label)")
        case "SessionEnd": description = (.cancelled, "Session closed without a final update")
        default: return nil
        }
        status = description.0
        summary = description.1
        // ISO timestamps can have only second precision. Distinguish events
        // sharing that instant without fingerprinting a prompt or tool input.
        if let stamp = timestamp {
            receipt = Self.key([String(stamp), name, description.1, model ?? ""])
        }
        self.receipt = receipt
        self.usage = usage
    }

    private static func toolSummary(_ name: String?) -> String {
        switch name {
        case "Read", "read_file", "read_many_files": return "Reading files"
        case "Grep", "Glob", "list_directory", "glob", "search_file_content": return "Searching the project"
        case "Write", "Edit", "MultiEdit", "replace", "write_file", "apply_patch": return "Editing files"
        case "Bash", "run_shell_command", "exec_command": return "Running a command"
        case "WebSearch", "WebFetch", "google_web_search", "web_fetch": return "Checking online sources"
        case "Task", "Agent", "spawn_agent": return "Delegating work"
        case "TodoWrite", "update_plan", "write_todos": return "Updating the plan"
        default: return name?.hasPrefix("mcp_") == true ? "Using a connected tool" : "Using a tool"
        }
    }

    private static func knownModel(_ value: String?, _ provider: AgentHookProvider) -> String? {
        guard let value, value.utf8.count < 64 else { return nil }
        let pattern: String
        switch provider {
        case .geminiCLI:
            let id = value.hasPrefix("models/") ? String(value.dropFirst(7)) : value
            return AgentProvider.geminiCLI.suggestedModels.contains(id) ? id : nil
        case .codex: pattern = #"^gpt-[1-9](?:\.[0-9])?(?:-codex)?(?:-(?:mini|nano|pro|max))?\z"#
        case .claude: pattern = #"^claude-(?:opus|sonnet|haiku)-[1-9](?:-[0-9])?\z"#
        }
        return value.range(of: pattern, options: .regularExpression) != nil ? value : nil
    }

    private static func instant(_ value: String) -> Double? {
        guard value.utf8.count <= 40 else { return nil }
        let iso = ISO8601DateFormatter()
        if value.contains(".") { iso.formatOptions.insert(.withFractionalSeconds) }
        return iso.date(from: value)?.timeIntervalSince1970
    }

    private static func validID(_ value: String) -> Bool {
        (1...256).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    // NUL can't occur in accepted IDs. Separate fields unambiguously.
    private static func key(_ fields: [String]) -> UUID {
        let digest = SHA256.hash(data: Data(fields.joined(separator: "\u{0}").utf8))
        return digest.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

/// Decode only the fields used above. Unknown keys are skipped. No transcript
/// lookup, model invocation, or access to files named anywhere in the event.
private struct HookInput: Decodable {
    let session_id, hook_event_name: String
    let turn_id, prompt_id, agent_id, tool_use_id, timestamp, cwd: String?
    let model, tool_name, notification_type, status, request_id, response_id: String?
    let attempt_number: Int?
    let token_usage: Tokens?
    let llm_request: Request?
    struct Request: Decodable { let model: String? }

    struct Tokens: Decodable {
        let input_tokens, output_tokens: Int
        let cached_input_tokens, cache_write_input_tokens: Int?
        var measurement: AgentUsage? {
            let value = AgentUsage(inputTokens: input_tokens, outputTokens: output_tokens,
                                   cachedInputTokens: cached_input_tokens, cacheWriteTokens: cache_write_input_tokens)
            do { try value.validate(); return value } catch { return nil }
        }
    }

    // User-wide hooks may run in the app's own CLI subprocess too. Those runs
    // already have their own precise progress and usage.
    var launchedByDaymark: Bool {
        guard let folder = cwd?.split(separator: "/").last, folder.hasPrefix("daymark-") else { return false }
        return UUID(uuidString: String(folder.dropFirst("daymark-".count))) != nil
    }
}
