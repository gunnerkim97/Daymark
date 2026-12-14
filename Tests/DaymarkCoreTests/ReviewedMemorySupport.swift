import XCTest
@testable import DaymarkCore

struct ReviewedTestSecrets: AgentSecrets {
    var beforeLookup: (@Sendable () throws -> Void)?
    func read(_ profile: AgentProfile) throws -> String? {
        guard let beforeLookup else { throw DaymarkError("Unexpected credential lookup") }
        try beforeLookup()
        return "test-only-value"
    }
    func set(_ key: String?, for profile: AgentProfile) throws { throw DaymarkError("Unexpected credential write") }
}

actor ReviewedTestTransport: AgentTransporting {
    private(set) var messages = [String]()
    private(set) var receivedKey = false
    let answer: String
    let action: (@Sendable () throws -> Void)?

    init(answer: String, action: (@Sendable () throws -> Void)? = nil) {
        self.answer = answer
        self.action = action
    }

    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        messages.append(message)
        receivedKey = key != nil
        progress("PRIVATE_PROGRESS \(message)")
        try action?()
        return AgentResponse(text: answer, model: "PRIVATE_MODEL_METADATA",
                             usage: AgentUsage(inputTokens: 102, outputTokens: 31))
    }
}

struct ReviewedTestSwitches: Record {
    static let kind = "preferences"
    var id = UUID()
    let disabled: [String]
}
