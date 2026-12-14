import Foundation

private let agentToolDirectories = [
    "/opt/homebrew/bin", "/usr/local/bin",
    NSHomeDirectory() + "/.local/bin", NSHomeDirectory() + "/.npm-global/bin",
    NSHomeDirectory() + "/.antigravity/bin",
    "/Applications/Codex.app/Contents/Resources", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
]

extension AgentProvider {
    public var executableURL: URL? {
        guard let name = executableName else { return nil }
        return agentToolDirectories.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}

enum AgentCLI {
    static func arguments(_ profile: AgentProfile) throws -> [String] {
        try profile.validate()
        var args: [String]
        switch profile.provider {
        case .codex:
            args = ["exec", "--json", "--ephemeral", "--sandbox", "read-only", "--skip-git-repo-check",
                    "--ignore-user-config", "--disable", "shell_tool", "--disable", "shell_snapshot",
                    "-c", "project_doc_max_bytes=0", "-c", "web_search=\"disabled\""]
        case .claude:
            args = ["-p", "--output-format", "stream-json", "--verbose", "--restricted", "--tools", "",
                    "--disallowedTools", "mcp__*", "--strict-mcp-config", "--no-session-persistence"]
        case .geminiCLI:
            // With stdin connected, the Gemini CLI enters non-interactive mode.
            args = ["--output-format", "stream-json", "--policy", "daymark.toml",
                    "--allowed-mcp-server-names", "daymark-no-servers"]
        case .antigravity:
            args = ["--input-format", "stream-json", "--output-format", "stream-json",
                    "--disable-slash-commands", "--sandbox", "--settings",
                    #"{"agentMode":"","toolPermission":"strict"}"#]
        default:
            throw DaymarkError("Choose a supported CLI connection.")
        }
        if !profile.model.isEmpty { args += ["--model", profile.model] }
        if profile.provider == .codex { args.append("-") }
        return args
    }

    static func standardInput(_ message: String, provider: AgentProvider) throws -> Data {
        switch provider {
        case .antigravity:
            var data = try JSONSerialization.data(withJSONObject: ["event": "user", "message": ["content": message]], options: [.sortedKeys])
            data.append(10)
            return data
        case .geminiCLI:
            // The CLI interprets @path before tool policy evaluation.
            let escaped = message.replacingOccurrences(of: "@", with: "\\@")
            return Data((escaped + "\n").utf8)
        default: return Data((message + "\n").utf8)
        }
    }

    static func run(profile: AgentProfile, message: String,
                    progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        guard let executable = profile.provider.executableURL else {
            throw DaymarkError("Install \(profile.provider.label) and sign in from Terminal first.")
        }
        return try await launch(executable: executable, arguments: arguments(profile), provider: profile.provider,
                                message: message, progress: progress)
    }

    static func launch(executable: URL, arguments: [String], provider: AgentProvider, message: String,
                       progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("daymark-\(UUID())", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }
        if provider == .geminiCLI {
            let policy = """
            [[rule]]
            toolName = "*"
            decision = "deny"
            priority = 999
            """
            try policy.write(to: directory.appendingPathComponent("daymark.toml"), atomically: true, encoding: .utf8)
        }
        let tool = Process()
        tool.executableURL = executable
        tool.arguments = arguments
        tool.currentDirectoryURL = directory
        tool.environment = [
            "HOME": NSHomeDirectory(), "USER": NSUserName(), "LOGNAME": NSUserName(),
            "PATH": agentToolDirectories.joined(separator: ":"), "TMPDIR": files.temporaryDirectory.path,
            "LANG": "en_US.UTF-8", "NO_COLOR": "1"
        ]
        let input = Pipe()
        let output = Pipe()
        tool.standardInput = input
        tool.standardOutput = output
        // Diagnostics can include user configuration. Surface a controlled error instead.
        tool.standardError = FileHandle.nullDevice
        let reader = output.fileHandleForReading
        let writer = input.fileHandleForWriting
        let readFD = reader.fileDescriptor
        let writeFD = writer.fileDescriptor
        guard fcntl(readFD, F_SETFL, O_NONBLOCK) == 0, fcntl(writeFD, F_SETFL, O_NONBLOCK) == 0,
              fcntl(writeFD, F_SETNOSIGPIPE, 1) == 0 else {
            throw DaymarkError("Could not configure the CLI input and output streams.")
        }

        progress("Starting \(provider.label)")
        try Task.checkCancellation()
        try tool.run()
        defer {
            try? reader.close()
            try? writer.close()
            if tool.isRunning {
                tool.terminate()
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                    if tool.isRunning { kill(tool.processIdentifier, SIGKILL) }
                }
            }
        }

        var pending = try standardInput(message, provider: provider)
        var buffer = Data()
        var scratch = [UInt8](repeating: 0, count: 32_768)
        var bytesRead = 0
        var parser = AgentCLIParser(provider: provider)
        while true {
            try Task.checkCancellation()
            if !pending.isEmpty {
                let wrote = pending.withUnsafeBytes { Darwin.write(writeFD, $0.baseAddress, $0.count) }
                if wrote > 0 {
                    pending.removeFirst(wrote)
                    if pending.isEmpty { try writer.close() }
                } else if wrote < 0 && errno != EAGAIN && errno != EINTR {
                    throw DaymarkError("The CLI closed its input. Check the installed version and login.")
                }
            }
            let count = Darwin.read(readFD, &scratch, scratch.count)
            if count > 0 {
                bytesRead += count
                guard bytesRead <= 8_388_608 else { throw DaymarkError("The CLI response was too large.") }
                buffer.append(contentsOf: scratch.prefix(count))
                while let newline = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    if let update = try parser.consume(line) { progress(update) }
                }
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                throw DaymarkError("Could not read the CLI response.")
            } else if !tool.isRunning {
                // The process may exit just after a nonblocking read. Drain any final bytes.
                let last = Darwin.read(readFD, &scratch, scratch.count)
                if last > 0 { buffer.append(contentsOf: scratch.prefix(last)); continue }
                break
            } else {
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        if !buffer.isEmpty {
            for line in buffer.split(separator: 10) { _ = try parser.consume(Data(line)) }
        }
        guard tool.terminationStatus == 0, parser.stream.didFinish else {
            throw DaymarkError("\(provider.label) exited without a result. Check its login, model, usage limits and installed version.")
        }
        return try parser.stream.response()
    }
}

struct AgentCLIParser {
    var stream: AgentStream
    private var showedSummary = false
    init(provider: AgentProvider) { stream = AgentStream(provider: provider) }

    /// Consume only typed events. A tool record, chain of thought, error payload or shell
    /// command can never become the generated answer.
    mutating func consume(_ data: Data) throws -> String? {
        guard let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if stream.provider == .antigravity { return try consumeAntigravity(row) }
        guard let type = row["type"] as? String else { return nil }
        if stream.provider == .geminiCLI { return try consumeGemini(row, type: type) }
        if stream.provider == .codex {
            switch type {
            case "turn.started": return "Codex is working on the request"
            case "item.completed":
                guard let item = row["item"] as? [String: Any], item["type"] as? String == "agent_message",
                      let text = item["text"] as? String else { return nil }
                stream.text = text
                return String(text.prefix(300).split(whereSeparator: \.isNewline).first ?? "").agentLine()
            case "turn.completed":
                stream.readUsage(row["usage"])
                stream.didFinish = true
            case "turn.failed": throw DaymarkError("Codex could not finish. Check its sign-in, selected model and usage limits.")
            default: break
            }
        } else {
            switch type {
            case "system":
                guard row["subtype"] as? String == "init" else { return nil }
                stream.model = row["model"] as? String ?? ""
                return "Claude Code is working on the request"
            case "assistant":
                guard let message = row["message"] as? [String: Any],
                      let content = message["content"] as? [[String: Any]],
                      let text = content.first(where: { $0["type"] as? String == "text" })?["text"] as? String else { return nil }
                return String(text.prefix(300).split(whereSeparator: \.isNewline).first ?? "").agentLine()
            case "result":
                guard row["is_error"] as? Bool != true, row["subtype"] as? String == "success" else {
                    throw DaymarkError("Claude Code could not finish. Check its sign-in, selected model and usage limits.")
                }
                stream.text = row["result"] as? String ?? ""
                stream.readUsage(row["usage"])
                stream.usage.estimatedCostUSD = row["total_cost_usd"] as? Double
                stream.didFinish = true
            default: break
            }
        }
        return nil
    }

    private mutating func consumeGemini(_ row: [String: Any], type: String) throws -> String? {
        switch type {
        case "init":
            stream.model = row["model"] as? String ?? ""
            return "Gemini CLI is working on the request"
        case "message":
            guard row["role"] as? String == "assistant", let chunk = row["content"] as? String else { return nil }
            stream.text += chunk
            return liveSummary()
        case "result":
            guard row["status"] as? String == "success" else {
                throw DaymarkError("Gemini CLI could not finish. Check your model and sign-in. For Google AI plans, try Antigravity CLI.")
            }
            if let stats = row["stats"] as? [String: Any] {
                stream.readUsage(stats)
                stream.usage.cachedInputTokens = stats["cached"] as? Int
                if let models = stats["models"] as? [String: Any], models.count == 1, let model = models.keys.first {
                    stream.model = model
                }
            }
            stream.didFinish = true
        default: break
        }
        return nil
    }

    private mutating func consumeAntigravity(_ row: [String: Any]) throws -> String? {
        switch row["event"] as? String {
        case "init":
            stream.model = (row["init"] as? [String: Any])?["model"] as? String ?? ""
            return "Antigravity is working on the request"
        case "step_update":
            guard let step = row["step_update"] as? [String: Any], step["step_type"] as? String == "agent_response",
                  let chunk = step["text_delta"] as? String else { return nil }
            stream.text += chunk
            return liveSummary()
        case "result":
            guard let result = row["result"] as? [String: Any], result["status"] as? String == "SUCCESS" else {
                throw DaymarkError("Antigravity could not finish. Use agy models in Terminal to check model access.")
            }
            stream.text = result["response"] as? String ?? ""
            if let stats = result["usage"] as? [String: Any] {
                stream.readUsage(stats)
                stream.usage.cachedInputTokens = stats["cache_read_tokens"] as? Int
            }
            stream.didFinish = true
        default: break
        }
        return nil
    }

    private mutating func liveSummary() -> String? {
        guard !showedSummary, stream.text.contains("\n") else { return nil }
        let line = String(stream.text.split(whereSeparator: \.isNewline).first ?? "").agentLine()
        guard !line.isEmpty, !line.hasPrefix("<think>") else { return nil }
        showedSummary = true
        return line
    }
}
