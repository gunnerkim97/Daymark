import XCTest
@testable import DaymarkCore

final class MCPToolCatalogTests: XCTestCase {
    private func entry(_ name: String, _ level: MCPTool.Access = .read) -> MCPTool {
        MCPTool(name: "daymark_" + name, description: "Test tool", access: level)
    }

    private var inventory: [MCPTool] {
        [entry("task_list"), entry("plan_day"), entry("task_add", .write),
         entry("note_show"), entry("note_add", .write), entry("worker_list"),
         entry("proposal_preview"), entry("proposal_submit", .proposal),
         entry("agent_profiles"), entry("worker_preview"), entry("worker_summarize", .model),
         entry("agent_run", .model), entry("not_yet_assigned")]
    }

    func testFocusedToolsStayInsideTheGrantedSet() throws {
        let planner = MCPToolCatalog(inventory, preset: .planner, grant: .read)
        XCTAssertEqual(planner.tools.map(\.name), ["daymark_plan_day", "daymark_task_list"])
        XCTAssertThrowsError(try planner.selecting([]))
        XCTAssertThrowsError(try planner.selecting(["daymark_note_show"]))
        XCTAssertThrowsError(try planner.selecting(["daymark_plan_day", "daymark_task_list"], excluding: true))
        let notes = MCPToolCatalog(inventory, preset: .research, grant: .propose)
        XCTAssertEqual(notes.tools.map(\.name), ["daymark_note_show", "daymark_proposal_preview", "daymark_proposal_submit"])
        XCTAssertThrowsError(try notes.selecting(["daymark_note_add"]))
        let monitor = MCPToolCatalog(inventory, preset: .monitor, grant: .write)
        XCTAssertFalse(monitor.tools.contains { $0.name == "daymark_worker_preview" || $0.name == "daymark_agent_profiles" })
        for preset in [MCPPreset.planner, .research, .monitor] {
            let model = MCPToolCatalog(inventory, preset: preset, grant: .models)
            let paid = model.tools.filter { $0.access == .model }
            XCTAssertEqual(paid.map(\.name), preset == .monitor ? ["daymark_worker_summarize"] : [])
            XCTAssertFalse(model.tools.contains { $0.name == "daymark_not_yet_assigned" })
        }
    }

    func testConfigurationsEscapeApplicationPathsAndPreserveToolSelection() throws {
        let executable = "/Applications/업무 \"notes\".app/Contents/MacOS/daymarkctl"
        func arguments(_ catalog: MCPToolCatalog, subset: Set<String>? = nil) throws -> [String] {
            let selected = subset ?? Set(catalog.tools.map(\.name))
            let text = try catalog.configuration(executable: executable, selected: selected)
            let result = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            let collection = result?["mcpServers"] as? [String: Any]
            let server = collection?["daymark"] as? [String: Any]
            XCTAssertEqual(server?["command"] as? String, executable)
            XCTAssertEqual(server?.count, 2)
            return try XCTUnwrap(server?["args"] as? [String])
        }
        let all = MCPToolCatalog(inventory, preset: .all, grant: .read)
        XCTAssertEqual(try arguments(all), ["mcp"])
        let planner = MCPToolCatalog(inventory, preset: .planner, grant: .read)
        XCTAssertEqual(try arguments(planner), ["mcp", "--preset", "planner"])
        let selected: Set<String> = ["daymark_plan_day"]
        XCTAssertEqual(try arguments(planner, subset: selected), ["mcp", "--preset", "planner", "--tools", "daymark_plan_day"])
        XCTAssertEqual(try arguments(planner.selecting(selected)), try arguments(planner, subset: selected))
        XCTAssertThrowsError(try arguments(planner, subset: []))
        XCTAssertThrowsError(try arguments(planner, subset: ["daymark_note_add"]))
        let edit = MCPToolCatalog(inventory, preset: .research, grant: .write)
        XCTAssertEqual(try arguments(edit, subset: ["daymark_note_show"]),
                       ["mcp", "--preset", "research", "--tools", "daymark_note_show"])
        XCTAssertEqual(try arguments(edit, subset: ["daymark_proposal_preview"]),
                       ["mcp", "--preset", "research", "--propose", "--tools", "daymark_proposal_preview"])
        let proposals = MCPToolCatalog(inventory, preset: .research, grant: .propose)
        XCTAssertEqual(try arguments(proposals, subset: ["daymark_proposal_submit", "daymark_note_show"]),
                       ["mcp", "--preset", "research", "--propose", "--tools", "daymark_note_show,daymark_proposal_submit"])
    }
}
