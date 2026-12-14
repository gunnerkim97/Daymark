import Foundation

/// Optional local terminal integrations. A template is text for review. It
/// never reads, modifies, enables or trusts an installed tool's settings.
public enum AgentHookProvider: String, CaseIterable, Sendable {
    case geminiCLI = "gemini-cli", claude, codex

    public var label: String {
        switch self {
        case .geminiCLI: return AgentProvider.geminiCLI.label
        case .claude: return AgentProvider.claude.label
        case .codex: return AgentProvider.codex.label
        }
    }

    public var settingsPath: String {
        switch self {
        case .geminiCLI: return ".gemini/settings.json"
        case .claude: return ".claude/settings.local.json"
        case .codex: return ".codex/hooks.json"
        }
    }

    var events: [String] {
        if self == .geminiCLI {
            return ["BeforeAgent", "BeforeModel", "BeforeTool", "Notification", "AfterAgent", "SessionEnd"]
        }
        let shared = ["UserPromptSubmit", "SubagentStart", "PreToolUse", "PermissionRequest",
                      "PostToolUse", "SubagentStop", "Stop", "Interrupt", "SessionEnd"]
        return shared + (self == .claude ? ["PostToolUseFailure", "StopFailure"] :
                            ["PreModelRequest", "PostModelRequest"])
    }

    /// Quote for the host's shell, then let the JSON encoder escape the result.
    /// Avoid provider-side path interpolation even inside shell quotes.
    public func template(executable: String, taskID: UUID? = nil) throws -> String {
        guard executable.hasPrefix("/"), executable.hasSuffix("/daymarkctl"),
              !executable.contains(where: { "{}$".contains($0) }),
              executable.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw DaymarkError("Choose a stable absolute path to daymarkctl without dollar signs or braces.")
        }
        let path = executable.replacingOccurrences(of: "'", with: "'\\''")
        var command = "'\(path)' agent hook --provider \(rawValue)"
        if let taskID { command += " --task \(taskID.uuidString)" }
        var hooks: [String: Any] = [:]
        for event in events {
            // Gemini accepts milliseconds. Claude and Codex accept seconds.
            // Short synchronous delivery preserves the order of a turn.
            var handler: [String: Any] = ["type": "command", "command": command,
                                          "timeout": self == .geminiCLI ? 1_000 : 1]
            if self == .geminiCLI { handler["name"] = "Daymark-\(event)" }
            hooks[event] = [["hooks": [handler]]]
        }
        let data = try JSONSerialization.data(withJSONObject: ["hooks": hooks],
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }
}
