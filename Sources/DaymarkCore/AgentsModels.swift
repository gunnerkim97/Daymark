import Foundation

public enum AgentProvider: String, CaseIterable, Codable, Sendable {
    case llamaCpp = "llama.cpp", omlx, lmStudio = "lm-studio", ollama
    case openAI = "openai", anthropic, gemini, compatible
    case codex, claude, geminiCLI = "gemini-cli", antigravity = "agy", external

    public var label: String {
        switch self {
        case .llamaCpp: return "llama.cpp"
        case .omlx: return "oMLX"
        case .lmStudio: return "LM Studio"
        case .ollama: return "Ollama"
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .gemini: return "Gemini API"
        case .compatible: return "OpenAI-compatible"
        case .codex: return "Codex CLI"
        case .claude: return "Claude Code"
        case .geminiCLI: return "Gemini CLI"
        case .antigravity: return "Antigravity CLI"
        case .external: return "External"
        }
    }

    public var defaultEndpoint: String {
        switch self {
        case .llamaCpp: return "http://127.0.0.1:8080/v1"
        case .omlx: return "http://127.0.0.1:8000/v1"
        case .lmStudio: return "http://127.0.0.1:1234/v1"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .openAI: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .compatible, .codex, .claude, .geminiCLI, .antigravity, .external: return ""
        }
    }

    public var isLocal: Bool { [.llamaCpp, .omlx, .lmStudio, .ollama].contains(self) }
    public var isCLI: Bool { [.codex, .claude, .geminiCLI, .antigravity].contains(self) }
    public var offersGemini: Bool { [.gemini, .geminiCLI, .antigravity].contains(self) }
    public var suggestedModels: [String] {
        offersGemini ? ["gemini-4-neon", "gemini-4-carbon", "gemini-4-hydrogen", "gemini-4-argon"] : []
    }
    public var requiresKey: Bool { [.openAI, .anthropic, .gemini].contains(self) }
    public var executableName: String? { self == .geminiCLI ? "gemini" : (isCLI ? rawValue : nil) }
}

/// Credentials are stored separately in the macOS Keychain.
public struct AgentProfile: Record {
    public static let kind = "agentProfile"
    public var id = UUID()
    public var name: String
    public var provider: AgentProvider
    public var model: String
    public var endpoint: String
    public var hasKey = false
    public var inputPrice: Double?
    public var outputPrice: Double?
    public var cachedPrice: Double?

    public init(name: String? = nil, provider: AgentProvider, model: String = "", endpoint: String? = nil) {
        self.name = name ?? provider.label
        self.provider = provider
        self.model = model
        self.endpoint = endpoint ?? provider.defaultEndpoint
    }

    public var modelLabel: String { model.isEmpty ? "CLI default" : model }
    public var destination: String {
        if provider.isCLI { return provider.label + " account" }
        return URL(string: endpoint)?.host ?? endpoint
    }

    public func validatedEndpoint() throws -> URL {
        let invalid = DaymarkError("Enter a base URL with a host and API path. Leave out credentials, query and fragment.")
        guard !provider.isCLI, provider != .external,
              let parsed = URLComponents(string: endpoint),
              let host = parsed.host?.lowercased(), !host.isEmpty,
              let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme),
              parsed.user == nil, parsed.password == nil, parsed.query == nil, parsed.fragment == nil,
              !endpoint.contains("\\"), !endpoint.contains(where: { $0.isWhitespace }),
              parsed.port.map({ (1...65535).contains($0) }) ?? true,
              let url = parsed.url else { throw invalid }
        let loopback = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        guard !provider.isLocal || loopback else {
            throw DaymarkError("Use a loopback host for local providers. Choose OpenAI-compatible for a remote server.")
        }
        guard scheme == "https" || loopback else {
            throw DaymarkError("Remote providers require an HTTPS URL.")
        }
        guard !provider.requiresKey || endpoint == provider.defaultEndpoint else {
            throw DaymarkError("Use the official API address or choose OpenAI-compatible.")
        }
        return url
    }

    public func validate() throws {
        guard provider != .external else { throw DaymarkError("External agents report their own activity.") }
        guard !name.agentTrimmed.isEmpty, name.count <= 80 else { throw DaymarkError("Give the connection a short name.") }
        guard model.count <= 240, !model.hasPrefix("-"), !model.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw DaymarkError("Use the exact model ID without spaces or flags.")
        }
        if !provider.isCLI {
            _ = try validatedEndpoint()
            guard !model.isEmpty else { throw DaymarkError("Enter a model ID or choose a detected model.") }
        }
        if provider.requiresKey && !hasKey { throw DaymarkError("Add an API key for \(provider.label).") }
        for rate in [inputPrice, outputPrice, cachedPrice].compactMap({ $0 }) {
            guard rate.isFinite, (0...1_000_000).contains(rate) else {
                throw DaymarkError("Enter a nonnegative price per million tokens.")
            }
        }
        guard (inputPrice == nil) == (outputPrice == nil) else {
            throw DaymarkError("Enter both input and output prices to estimate costs.")
        }
    }
}

public enum AgentRole: String, Codable, CaseIterable, Sendable {
    case assistant, planner, researcher, reviewer, writer

    public var label: String { rawValue.capitalized }
    public var symbol: String {
        switch self {
        case .assistant: return "bubble.left.and.text.bubble.right"
        case .planner: return "checklist"
        case .researcher: return "books.vertical"
        case .reviewer: return "text.magnifyingglass"
        case .writer: return "pencil.line"
        }
    }
    public var example: String {
        switch self {
        case .assistant: return "What deserves my attention next, and why?"
        case .planner: return "Break this into concrete steps I can finish in one sitting."
        case .researcher: return "Compare the evidence in these notes and identify open questions."
        case .reviewer: return "Find assumptions and risks in this plan. Suggest fixes."
        case .writer: return "Draft a concise update with the decision and next steps."
        }
    }
    var instruction: String {
        switch self {
        case .assistant: return "Answer the request directly and suggest a useful next action if relevant."
        case .planner: return "Turn this into a small, ordered plan. Write one actionable step per line, beginning with '- '."
        case .researcher: return "Synthesize the supplied sources. Cite their titles inline. Distinguish evidence, inference and gaps. Never invent references."
        case .reviewer: return "Review the proposal. Describe the most consequential risks first and give a specific mitigation for each."
        case .writer: return "Draft concise copy for the stated audience, ready for the user to edit. Preserve facts and mark missing details."
        }
    }
}

public enum AgentStatus: String, CaseIterable, Codable, Sendable {
    case queued, running, blocked, completed, failed, cancelled, awaitingWorker
    public var isTerminal: Bool { self == .completed || self == .failed || self == .cancelled }
    public var label: String {
        switch self {
        case .blocked: return "Needs you"
        case .awaitingWorker: return "Replied"
        case .completed: return "Complete"
        default: return rawValue.capitalized
        }
    }
}

public struct AgentRequest: Codable, Equatable, Sendable {
    public var prompt: String
    public var profileID: UUID?
    public var role: AgentRole
    public var taskID: UUID?
    public var noteIDs: [UUID]
    public var parentRunID: UUID?
    public var historyLimit: Int?
    public init(prompt: String, profileID: UUID? = nil, role: AgentRole = .assistant,
                taskID: UUID? = nil, noteIDs: [UUID] = [], parentRunID: UUID? = nil, historyLimit: Int? = nil) {
        self.prompt = prompt
        self.profileID = profileID
        self.role = role
        self.taskID = taskID
        self.noteIDs = noteIDs
        self.parentRunID = parentRunID
        self.historyLimit = historyLimit
    }
}

public struct AgentRun: Record {
    public static let kind = "agentRun"
    public var id = UUID()
    public var title: String
    public var role: AgentRole
    public var taskID: UUID?
    public var noteIDs: [UUID]
    public var parentRunID: UUID?
    public var historyLimit: Int?
    public var profileID: UUID?
    public var agent: String
    public var teamMemberID: UUID?
    public var teamMemberName: String?
    public var teamBatchID: UUID?
    public var comparison: AnswerComparison.Receipt?
    /// A single reviewed, masked message. The mapping never leaves the window.
    public internal(set) var maskedDraft: Bool?
    /// Diary requests keep only status and measurements here. The reviewed
    /// prompt and returned words live in the temporary writing session.
    public internal(set) var diaryAssist: Bool?
    public var provider: AgentProvider
    public var model: String
    public var prompt: String
    public var status: AgentStatus
    public var summary: String
    public var activity: [AgentActivity]?
    public var output = ""
    public var usage = AgentUsage()
    public var createdAt = Date()
    public var updatedAt = Date()
    public var startedAt: Date?
    public var finishedAt: Date?
    public var sequence = 0
    /// Explicitly opted-in external clients only. Observational hooks never set this.
    public var acceptsQuestions: Bool?
    public var destination: String?
    /// A separately reviewed extraction. Never eligible for session handoffs.
    public internal(set) var memoryExtraction: Bool?
    /// A one-time question about selected evidence. No question or answer is saved.
    public internal(set) var memoryAnswer: Bool?
    public var reviewedMemoryRun: Bool { memoryExtraction == true || memoryAnswer == true }
    /// The receipt points into the removable index. The prompt stays unchanged.
    public internal(set) var memoryReceiptID: UUID?
    var pendingMemory: AgentMemoryPacket?
    var fingerprint: String?
    var ownerProcessID: Int32?

    public init(title: String, agent: String, provider: AgentProvider, model: String = "",
                request: AgentRequest = AgentRequest(prompt: "")) {
        self.title = title
        self.agent = agent
        self.provider = provider
        self.model = model
        self.role = request.role
        self.taskID = request.taskID
        self.noteIDs = request.noteIDs
        self.parentRunID = request.parentRunID
        self.historyLimit = request.historyLimit
        self.prompt = request.prompt
        self.profileID = request.profileID
        self.status = .queued
        self.summary = "Waiting to start"
    }

    public var request: AgentRequest {
        AgentRequest(prompt: prompt, profileID: profileID, role: role, taskID: taskID, noteIDs: noteIDs, parentRunID: parentRunID, historyLimit: historyLimit)
    }

    public var suggestedSteps: [String] {
        var seen = Set<String>()
        return output.split(whereSeparator: \.isNewline).compactMap { raw -> String? in
            let line = String(raw).agentTrimmed
            let stripped = line.replacingOccurrences(
                of: #"^(?:[-*•]|[0-9]+[.)])\s+(?:\[[ xX]\]\s+)?"#, with: "", options: .regularExpression
            ).agentTrimmed
            guard stripped != line, !stripped.isEmpty, stripped.count <= 300,
                  seen.insert(stripped.lowercased()).inserted else { return nil }
            return stripped
        }.prefix(24).map { $0 }
    }
}

extension String {
    var agentTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    func agentLine(limit: Int = 160) -> String {
        let line = split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }
}
