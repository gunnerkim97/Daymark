import XCTest
@testable import DaymarkCore

final class AgentsProviderTests: XCTestCase {
    private func frame(_ value: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: value) }
    private func object(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(data)) as? [String: Any])
    }

    func testLocalProviderPresetsUseCommonChatInterface() throws {
        let providers: [AgentProvider: Int] = [.llamaCpp: 8080, .omlx: 8000, .lmStudio: 1234, .ollama: 11434]
        for (provider, port) in providers {
            let profile = AgentProfile(provider: provider, model: "model:profile")
            let request = try AgentTransport.request(profile: profile, key: nil, message: "Request")
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:\(port)/v1/chat/completions")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let payload = try object(request.httpBody)
            XCTAssertEqual(payload["stream"] as? Bool, false)
            XCTAssertEqual(payload["model"] as? String, "model:profile")
            XCTAssertEqual((payload["messages"] as? [[String: String]])?.first?["content"], "Request")
            let listing = try AgentTransport.request(profile: profile, key: nil, message: nil)
            XCTAssertEqual(listing.url?.path, "/v1/models")
            XCTAssertNil(listing.httpBody)
            XCTAssertEqual(listing.httpMethod, "GET")
            var stream = AgentStream(provider: provider)
            try stream.read(frame(["choices": [["message": ["content": "<think>internal</think>Answer"]]],
                                   "usage": ["prompt_tokens": 9, "completion_tokens": 15]]))
            XCTAssertEqual(try stream.response().text, "Answer")
            XCTAssertEqual(try stream.response().usage.totalTokens, 24)
        }
    }

    func testGoogleAPIAndCLIsPreserveModelSelections() throws {
        for id in ["gemini-4-neon", "gemini-4-carbon", "gemini-4-hydrogen", "gemini-4-argon"] {
            let google = AgentProfile(provider: .gemini, model: id)
            let request = try AgentTransport.request(profile: google, key: "test", message: "hello")
            XCTAssertEqual(request.url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions")
            XCTAssertEqual(try object(request.httpBody)["model"] as? String, id)
            for provider: AgentProvider in [.geminiCLI, .antigravity] {
                XCTAssertTrue(provider.suggestedModels.contains(id))
                let profile = AgentProfile(provider: provider, model: id)
                let args = try AgentCLI.arguments(profile)
                XCTAssertTrue(args.contains("--model"))
                XCTAssertTrue(args.contains(id))
                XCTAssertTrue(args.contains("stream-json"))
                XCTAssertFalse(args.contains("--yolo"))
            }
        }
        XCTAssertEqual(AgentProvider.geminiCLI.executableName, "gemini")
        XCTAssertEqual(AgentProvider.antigravity.executableName, "agy")
        let payload = try AgentCLI.standardInput("Request\nSecond line", provider: .antigravity)
        let event = try object(payload)
        XCTAssertEqual(event["event"] as? String, "user")
        XCTAssertEqual((event["message"] as? [String: String])?["content"], "Request\nSecond line")
        XCTAssertEqual(payload.split(separator: 10).count, 1)
        let text = try AgentCLI.standardInput("Read @example", provider: .geminiCLI)
        XCTAssertEqual(String(decoding: text, as: UTF8.self), "Read \\@example\n")
    }

    func testOpenAIStreamIncludesUsageWithoutDuplicateCacheHits() throws {
        let profile = AgentProfile(provider: .openAI, model: "test")
        let request = try AgentTransport.request(profile: profile, key: "test", message: "Request")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test")
        XCTAssertEqual((try object(request.httpBody)["stream_options"] as? [String: Bool])?["include_usage"], true)
        var parser = AgentStream(provider: .openAI)
        try parser.read(frame(["model": "actual", "choices": [["delta": ["content": "Hello"]]]]))
        XCTAssertThrowsError(try parser.response())
        try parser.read(frame(["choices": [["delta": ["content": " there"], "finish_reason": "stop"]]]))
        try parser.read(frame(["choices": [], "usage": ["prompt_tokens": 100, "completion_tokens": 20,
                                                             "prompt_tokens_details": ["cached_tokens": 95]]]))
        let result = try parser.response()
        XCTAssertEqual(result.text, "Hello there")
        XCTAssertEqual(result.model, "actual")
        XCTAssertEqual(result.usage.totalTokens, 120)
        XCTAssertEqual(result.usage.cachedInputTokens, 95)
    }

    func testAnthropicCachesAreDistinctFromOrdinaryInput() throws {
        let profile = AgentProfile(provider: .anthropic, model: "test")
        let request = try AgentTransport.request(profile: profile, key: "test", message: "Request")
        XCTAssertEqual(request.url?.path, "/v1/messages")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        var parser = AgentStream(provider: .anthropic)
        try parser.read(frame(["type": "message_start", "message": [
            "model": "actual", "usage": ["input_tokens": 50, "cache_read_input_tokens": 25,
                                         "cache_creation_input_tokens": 15, "output_tokens": 1]
        ]]))
        try parser.read(frame(["type": "content_block_delta", "delta": ["type": "thinking_delta", "thinking": "private"]]))
        try parser.read(frame(["type": "content_block_delta", "delta": ["type": "text_delta", "text": "Answer"]]))
        try parser.read(frame(["type": "message_delta", "usage": ["output_tokens": 10]]))
        try parser.read(frame(["type": "message_stop"]))
        let result = try parser.response()
        XCTAssertEqual(result.text, "Answer")
        XCTAssertEqual(result.usage.inputTokens, 90)
        XCTAssertEqual(result.usage.totalTokens, 100)
        XCTAssertEqual(result.model, "actual")
    }

    func testGeminiCLICombinesOnlyAssistantDeltasAndUsesFinalStats() throws {
        var parser = AgentCLIParser(provider: .geminiCLI)
        _ = try parser.consume(frame(["type": "init", "model": "auto"]))
        XCTAssertNil(try parser.consume(frame(["type": "message", "role": "user", "content": "secret"])))
        _ = try parser.consume(frame(["type": "message", "role": "assistant", "content": "A short ", "delta": true]))
        let summary = try parser.consume(frame(["type": "message", "role": "assistant", "content": "summary.\nAnswer", "delta": true]))
        XCTAssertEqual(summary, "A short summary.")
        _ = try parser.consume(frame(["type": "result", "status": "success", "stats": [
            "input_tokens": 120, "output_tokens": 21, "cached": 99, "models": ["gemini-4-neon": ["total_tokens": 141]]
        ]]))
        XCTAssertEqual(parser.stream.model, "gemini-4-neon")
        XCTAssertEqual(parser.stream.text, "A short summary.\nAnswer")
        XCTAssertEqual(parser.stream.usage.totalTokens, 141)
        XCTAssertEqual(parser.stream.usage.cachedInputTokens, 99)
        XCTAssertTrue(parser.stream.didFinish)
        XCTAssertThrowsError(try parser.consume(frame(["type": "result", "status": "error"])))
    }

    func testAntigravityTotalsComeFromResultOnce() throws {
        var parser = AgentCLIParser(provider: .antigravity)
        _ = try parser.consume(frame(["event": "init", "init": ["model": "gemini-4-carbon"]]))
        XCTAssertNil(try parser.consume(frame(["event": "step_update", "step_update": [
            "step_type": "user_input", "text_delta": "Private prompt"
        ]])))
        let summary = try parser.consume(frame(["event": "step_update", "step_update": [
            "step_type": "agent_response", "text_delta": "Outcome\nMore", "usage": ["total_tokens": 1234]
        ]]))
        XCTAssertEqual(summary, "Outcome")
        _ = try parser.consume(frame(["event": "result", "result": ["status": "SUCCESS", "response": "Outcome\nMore",
            "usage": ["input_tokens": 100, "output_tokens": 42, "thinking_tokens": 32, "cache_read_tokens": 93]
        ]]))
        XCTAssertEqual(parser.stream.model, "gemini-4-carbon")
        XCTAssertEqual(parser.stream.text, "Outcome\nMore")
        XCTAssertEqual(parser.stream.usage.totalTokens, 142)
        XCTAssertEqual(parser.stream.usage.cachedInputTokens, 93)
        XCTAssertThrowsError(try parser.consume(frame(["event": "result", "result": ["status": "ERROR"]])))
    }

    func testCodexAndClaudeUseOnlyFinalUsageAndText() throws {
        var codex = AgentCLIParser(provider: .codex)
        let flags = try AgentCLI.arguments(AgentProfile(provider: .codex))
        XCTAssertTrue(flags.contains("read-only"))
        XCTAssertTrue(flags.contains("--ignore-user-config"))
        XCTAssertEqual(flags.last, "-")
        _ = try codex.consume(frame(["type": "item.completed", "item": ["type": "reasoning", "text": "private"]]))
        XCTAssertTrue(codex.stream.text.isEmpty)
        _ = try codex.consume(frame(["type": "item.completed", "item": ["type": "agent_message", "text": "Answer"]]))
        _ = try codex.consume(frame(["type": "turn.completed", "usage": ["input_tokens": 15,
                                  "cached_input_tokens": 10, "output_tokens": 3]]))
        XCTAssertEqual(codex.stream.text, "Answer")
        XCTAssertEqual(codex.stream.usage.totalTokens, 18)
        var claude = AgentCLIParser(provider: .claude)
        _ = try claude.consume(frame(["type": "result", "subtype": "success", "result": "Answer", "total_cost_usd": 0.2,
                                      "usage": ["input_tokens": 15, "cache_read_input_tokens": 10, "output_tokens": 3]]))
        XCTAssertEqual(claude.stream.usage.totalTokens, 28)
        XCTAssertEqual(claude.stream.usage.estimatedCostUSD, 0.2)
        XCTAssertTrue(try AgentCLI.arguments(AgentProfile(provider: .claude)).contains("--restricted"))
    }

    func testRealProcessPipesSupportLargeRequestsAndSplitJSONLines() async throws {
        let script = """
        /bin/cat >/dev/null
        printf '%s' '{"type":"item.completed","item":{"type":"agent_message",'
        printf '%s\\n' '"text":"Fixture result"}}'
        printf '%s' '{"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":5}}'
        """
        let result = try await AgentCLI.launch(executable: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", script],
                                               provider: .codex, message: String(repeating: "시", count: 50_000)) { _ in }
        XCTAssertEqual(result.text, "Fixture result")
        XCTAssertEqual(result.usage.totalTokens, 15)
    }
}
