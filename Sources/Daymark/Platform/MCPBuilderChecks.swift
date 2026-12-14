#if DEBUG
import SwiftUI
import AppKit
import DaymarkCore

extension InteractionChecks {
    func mcpBuilderChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("A private MCP fixture is required.") }
        // Inject a tiny catalog and a local capture. The checks never touch
        // another application, the Mac pasteboard or a real MCP client.
        func entry(_ name: String, _ level: MCPTool.Access = .read) -> MCPTool {
            MCPTool(name: "daymark_" + name, description: "A short tool description.", access: level)
        }
        let tools = [entry("plan_day"), entry("task_list"), entry("task_add", .write),
                     entry("note_show"), entry("note_add", .write), entry("worker_list"),
                     entry("proposal_preview"), entry("proposal_submit", .proposal)]
        let path = "/Applications/Daymark.app/Contents/MacOS/daymarkctl"
        var captured: [String] = []
        let chooser = MCPBuilder(declared: tools, executable: path) { text in
            captured.append(text)
            return true
        }
        let content = NSHostingView(rootView: chooser.foregroundStyle(.ink).tint(.brand).background(.canvas))
        let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                   styleMask: [.borderless], backing: .buffered, defer: false)
        defer { panel.orderOut(nil) }
        panel.isReleasedWhenClosed = false
        panel.alphaValue = 0
        panel.contentView = content
        panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
        panel.orderBack(nil)
        try await Task.sleep(for: .milliseconds(470))
        func tap(_ x: CGFloat, _ top: CGFloat) async throws {
            try await click(panel, x: x, y: MCPBuilder.height - top)
        }
        func check(_ arguments: [String], _ description: String) async throws {
            let prior = captured.count
            try await tap(485, 466)
            guard captured.count == prior + 1, let text = captured.last,
                  let all = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let servers = all["mcpServers"] as? [String: Any],
                  let target = servers["daymark"] as? [String: Any] else {
                throw DaymarkError("The builder must provide a configuration for \(description).")
            }
            try expect(target["args"] as? [String] == ["mcp"] + arguments && target["command"] as? String == path,
                       description)
        }
        try await check(["--preset", "planner"], "MCP starts with read-only planning")
        try await tap(37, 243)
        try await check(["--preset", "planner", "--tools", "daymark_task_list"], "Unchecking a tool pins the remaining names")
        try await tap(507, 196)
        let before = captured.count
        try await tap(485, 466)
        try expect(captured.count == before, "Clearing all tools never exports broad access")
        try await tap(408, 196)
        try await tap(182, 156)
        try await check(["--preset", "planner", "--propose"], "The proposal grant never adds direct writes")
        try await tap(260, 156)
        try await check(["--preset", "planner", "--write"], "Explicit Write keeps the planning preset")
        try await tap(198, 72)
        try await check(["--preset", "research"], "Changing presets resets access to read only")
        try await tap(332, 72)
        try await tap(486, 156)
        try await check(["--preset", "monitor"], "The configuration preview copies the displayed monitor grant")
        try await tap(478, 72)
        try await check([], "All tools still offers the original read-only setup")
        try await tap(78, 72)
        try await key(panel, "f", code: 3, flags: .command)
        func field(_ view: NSView) -> NSTextView? {
            if let value = view as? NSTextView { return value }
            for child in view.subviews { if let value = field(child) { return value } }
            return nil
        }
        guard let search = field(content) else { throw DaymarkError("Expected an MCP tool filter.") }
        search.insertText("task_list", replacementRange: NSRange(location: 0, length: 0))
        try await Task.sleep(for: .milliseconds(300))
        try await tap(495, 196)
        try await check(["--preset", "planner", "--tools", "daymark_plan_day"],
                        "Clear matches keeps tools outside the current filter")
    }
}
#endif
