import XCTest
@testable import DaymarkCore

final class AgentHookTests: XCTestCase {
    private func service() throws -> AgentService {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return AgentService(database: try Database(url: dir.appendingPathComponent("hooks.sqlite")))
    }

    private func event(_ provider: AgentHookProvider, _ name: String,
                       _ fields: [String: Any] = [:], session: String = "fake-session",
                       turn: String = "one", millisecond: Int = 0) throws -> AgentHookEvent {
        var raw: [String: Any] = ["session_id": session, "hook_event_name": name]
        switch provider {
        case .geminiCLI: raw["timestamp"] = String(format: "2026-12-14T12:00:00.%03dZ", millisecond)
        case .claude: raw["prompt_id"] = turn
        case .codex: raw["turn_id"] = turn
        }
        raw.merge(fields, uniquingKeysWith: { _, new in new })
        return try XCTUnwrap(AgentHookEvent(provider: provider, data: JSONSerialization.data(withJSONObject: raw)))
    }

    func testGeminiLifecycleHasOneRecordPerRequestAndRespectsOrdering() throws {
        let agent = try service()
        let task = WorkItem(title: "Check accessibility")
        try agent.database.save(task)
        let start = try event(.geminiCLI, "BeforeAgent")
        let run = try XCTUnwrap(agent.observe(start, taskID: task.id))
        XCTAssertEqual(run.taskID, task.id)
        XCTAssertEqual(run.agent, "Gemini CLI")
        XCTAssertNil(try agent.observe(start, taskID: task.id))
        let call = try event(.geminiCLI, "BeforeModel", ["llm_request": ["model": "gemini-4-carbon"]], millisecond: 1)
        XCTAssertEqual(try agent.observe(call)?.model, "gemini-4-carbon")
        let file = try event(.geminiCLI, "BeforeTool", ["tool_name": "read_file"], millisecond: 2)
        XCTAssertEqual(try agent.observe(file)?.summary, "Reading files")
        let alert = try event(.geminiCLI, "Notification", ["notification_type": "ToolPermission"], millisecond: 3)
        XCTAssertEqual(try agent.observe(alert)?.status, .blocked)
        XCTAssertNil(try agent.observe(file))
        let end = try event(.geminiCLI, "AfterAgent", millisecond: 4)
        let result = try XCTUnwrap(agent.observe(end))
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.id, run.id)
        XCTAssertEqual(result.activity?.last?.summary, "Finished responding")
        XCTAssertNil(try agent.observe(end))
        XCTAssertNil(result.usage.totalTokens)
        let next = try XCTUnwrap(agent.observe(event(.geminiCLI, "BeforeAgent", millisecond: 5)))
        XCTAssertNotEqual(next.id, run.id)
        XCTAssertNil(try agent.observe(end))
        XCTAssertEqual(try agent.database.all(AgentRun.self).count, 2)
        XCTAssertEqual(try agent.observe(event(.geminiCLI, "SessionEnd", millisecond: 6))?.status, .cancelled)
    }

    func testGeminiEventsSharingAnInstantAndSwitchingModels() throws {
        let agent = try service()
        let start = try event(.geminiCLI, "BeforeAgent")
        let first = try event(.geminiCLI, "BeforeModel", ["llm_request": ["model": "models/gemini-4-neon"]])
        let second = try event(.geminiCLI, "BeforeModel", ["llm_request": ["model": "gemini-4-carbon"]])
        _ = try agent.observe(start)
        XCTAssertEqual(try agent.observe(first)?.model, "gemini-4-neon")
        _ = try agent.observe(second)
        XCTAssertNil(try agent.observe(start))
        XCTAssertNil(try agent.observe(first))
        let done = try XCTUnwrap(agent.observe(event(.geminiCLI, "AfterAgent")))
        XCTAssertEqual(done.status, .completed)
        XCTAssertEqual(done.model, "Multiple models")
        XCTAssertEqual(try agent.database.all(AgentRun.self).count, 1)
    }

    func testKnownGoogleModelsAndUntrustedStrings() throws {
        for model in ["gemini-4-neon", "gemini-4-carbon", "gemini-4-argon", "gemini-4-hydrogen"] {
            XCTAssertEqual(try event(.geminiCLI, "BeforeModel", ["llm_request": ["model": model]]).model, model)
        }
        let agent = try service()
        let sentinel = "fixture-PRIVATE"
        let privateFields: [String: Any] = [
            "prompt": sentinel, "transcript_path": sentinel, "last_assistant_message": sentinel,
            "model": "gpt-5-" + sentinel, "tool_name": "mcp_" + sentinel, "tool_input": ["command": sentinel],
            "tool_response": ["error": sentinel], "cwd": "/tmp/" + sentinel, "tool_use_id": sentinel
        ]
        for name in ["UserPromptSubmit", "PreToolUse", "Stop"] {
            let input = try event(.codex, name, privateFields, session: sentinel, turn: sentinel)
            let run = try XCTUnwrap(agent.observe(input))
            XCTAssertTrue(run.prompt.isEmpty && run.output.isEmpty && run.model.isEmpty)
            let text = String(decoding: try Database.encoder().encode(run), as: UTF8.self)
            XCTAssertFalse(text.contains(sentinel))
        }
        let backup = agent.database.url.deletingLastPathComponent().appendingPathComponent("test.sqlite")
        try agent.database.backup(to: backup)
        XCTAssertNil(try Data(contentsOf: backup).range(of: Data(sentinel.utf8)))
    }

    func testSeparateWorkersAndUntouchedParentAcrossClients() throws {
        for provider in [AgentHookProvider.codex, .claude] {
            let agent = try service()
            let other = AgentService(database: try Database(url: agent.database.url))
            let root = try XCTUnwrap(agent.observe(event(provider, "UserPromptSubmit")))
            let one = ["agent_id": "A"]
            let two = ["agent_id": "B"]
            let first = try XCTUnwrap(other.observe(event(provider, "SubagentStart", one)))
            let second = try XCTUnwrap(agent.observe(event(provider, "SubagentStart", two)))
            XCTAssertNotEqual(first.id, second.id)
            XCTAssertNotEqual(first.title, second.title)
            let call = try event(provider, "PreToolUse", ["agent_id": "A", "tool_name": "Edit",
                                                          "tool_use_id": "call"], turn: "worker-turn")
            XCTAssertEqual(try agent.observe(call)?.id, first.id)
            XCTAssertNil(try other.observe(call))
            XCTAssertEqual(try other.observe(event(provider, "PermissionRequest", two))?.status, .blocked)
            XCTAssertEqual(try agent.observe(event(provider, "SubagentStop", one))?.id, first.id)
            XCTAssertEqual(try agent.database.get(AgentRun.self, id: second.id)?.status, .blocked)
            XCTAssertEqual(try other.database.get(AgentRun.self, id: root.id)?.status, .running)
            XCTAssertEqual(try agent.observe(event(provider, "Stop"))?.id, root.id)
            XCTAssertEqual(try other.observe(event(provider, "SubagentStop", two))?.id, second.id)
            XCTAssertTrue(try agent.database.all(AgentRun.self).allSatisfy { $0.status == .completed })
        }
    }

    func testCodexUsageCountsOnlyDistinctMeasuredRequests() throws {
        let agent = try service()
        let start = try event(.codex, "UserPromptSubmit", ["model": "gpt-5.4"])
        let run = try XCTUnwrap(agent.observe(start))
        XCTAssertEqual(run.model, "gpt-5.4")
        var request: [String: Any] = [
            "request_id": "R", "attempt_number": 1, "status": "failed",
            "token_usage": ["input_tokens": 50, "cached_input_tokens": 6, "output_tokens": 12,
                            "reasoning_output_tokens": 7, "cache_write_input_tokens": 1]
        ]
        let first = try event(.codex, "PostModelRequest", request)
        XCTAssertEqual(try agent.observe(first)?.usage.totalTokens, 62)
        request["attempt_number"] = 2
        request["status"] = "completed"
        let second = try event(.codex, "PostModelRequest", request)
        XCTAssertEqual(try agent.observe(second)?.usage.totalTokens, 124)
        XCTAssertNil(try agent.observe(first))
        request["request_id"] = nil
        XCTAssertNil(try event(.codex, "PostModelRequest", request).usage)
        request["response_id"] = "Response"
        request["token_usage"] = ["input_tokens": 2, "cached_input_tokens": 3, "output_tokens": 6]
        XCTAssertNil(try event(.codex, "PostModelRequest", request).usage)
        let done = try XCTUnwrap(agent.observe(event(.codex, "Stop")))
        XCTAssertEqual(done.usage, AgentUsage(inputTokens: 100, outputTokens: 24, cachedInputTokens: 12, cacheWriteTokens: 2))
        XCTAssertNil(try agent.observe(second))
        XCTAssertNil(try agent.observe(start))
        XCTAssertEqual(AgentUsageReport(runs: try agent.database.all(AgentRun.self)).totals.totalTokens, 124)
    }

    func testLastTurnCannotCloseNextOrReopenDeletedOrCancelledRun() throws {
        let agent = try service()
        let start = try event(.claude, "UserPromptSubmit")
        let first = try XCTUnwrap(agent.observe(start))
        let next = try event(.claude, "UserPromptSubmit", turn: "two")
        let second = try XCTUnwrap(agent.observe(next))
        XCTAssertEqual(try agent.database.get(AgentRun.self, id: first.id)?.status, .cancelled)
        XCTAssertNil(try agent.observe(event(.claude, "Stop")))
        XCTAssertNil(try agent.observe(start))
        _ = try agent.cancel(second.id)
        XCTAssertNil(try agent.observe(event(.claude, "StopFailure", turn: "two")))
        XCTAssertNil(try agent.observe(next))
        try agent.database.delete(AgentRun.self, id: second.id)
        XCTAssertNil(try agent.observe(next))
        XCTAssertEqual(try agent.database.all(AgentRun.self).count, 1)
        _ = try agent.observe(event(.claude, "UserPromptSubmit", turn: "three"))
        XCTAssertEqual(try agent.observe(event(.claude, "StopFailure", turn: "three"))?.status, .failed)
    }

    func testDisabledModuleAndMissingTaskLeaveWorkspaceAlone() throws {
        struct State: Record {
            static let kind = "preferences"
            var id = UUID()
            let disabled: Set<String>
        }
        let agent = try service()
        let event = try event(.codex, "UserPromptSubmit")
        XCTAssertThrowsError(try agent.observe(event, taskID: UUID()))
        try agent.database.save(State(disabled: ["agents"]))
        XCTAssertNil(try agent.observe(event))
        XCTAssertTrue(try agent.database.all(AgentRun.self).isEmpty)
    }

    func testUnknownMalformedOverlongAndInternalEventsAreIgnored() throws {
        for raw in [
            ["session_id": "S", "hook_event_name": "Unset"],
            ["session_id": "", "hook_event_name": "BeforeAgent"],
            ["session_id": "S", "hook_event_name": "BeforeAgent", "timestamp": "not-a-date"],
            ["session_id": "S", "hook_event_name": "AfterModel", "timestamp": "2026-12-14T12:00:00Z"],
            ["session_id": "S", "hook_event_name": "BeforeAgent", "timestamp": "2026-12-14T12:00:00Z",
             "cwd": "/tmp/daymark-\(UUID())"]
        ] {
            let bytes = try JSONSerialization.data(withJSONObject: raw)
            XCTAssertNil(AgentHookEvent(provider: .geminiCLI, data: bytes))
        }
        XCTAssertNil(AgentHookEvent(provider: .claude, data: Data("invalid".utf8)))
        let long = Data(repeating: 0x20, count: AgentHookEvent.byteLimit + 1)
        XCTAssertNil(AgentHookEvent(provider: .codex, data: long))
    }

    func testProviderTemplatesHaveExplicitCommandsAndBoundedTimeouts() throws {
        for provider in AgentHookProvider.allCases {
            let task = UUID()
            let path = "/Applications/My Mac's App.app/Contents/MacOS/daymarkctl"
            let raw = try provider.template(executable: path, taskID: task)
            let document = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any])
            let events = try XCTUnwrap(document["hooks"] as? [String: [[String: [[String: Any]]]]])
            XCTAssertEqual(Set(events.keys), Set(provider.events))
            for event in events.values {
                let command = try XCTUnwrap(event.first?["hooks"]?.first)
                XCTAssertEqual(command["timeout"] as? Int, provider == .geminiCLI ? 1000 : 1)
                XCTAssertEqual(command["command"] as? String,
                               "'/Applications/My Mac'\\''s App.app/Contents/MacOS/daymarkctl' agent hook --provider \(provider.rawValue) --task \(task.uuidString)")
            }
            XCTAssertThrowsError(try provider.template(executable: "daymarkctl"))
            XCTAssertThrowsError(try provider.template(executable: "/tmp/$PROJECT_DIR/daymarkctl"))
        }
    }
}
