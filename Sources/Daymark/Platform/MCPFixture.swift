#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor
enum MCPFixture {
    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        if name == "mcpSettings" {
            return (AnyView(MCPAccessCard().padding(18).frame(width: 502)), .zero)
        }
        guard let entries = try? MCPInventory.read() else {
            return (AnyView(Text("Build daymarkctl to preview MCP tools.").padding()), .zero)
        }
        let role: MCPPreset = name == "mcpResearch" || name == "mcpJSON" ? .research : name == "mcpMonitor" ? .monitor : .planner
        let grant: MCPGrant = name == "mcpPropose" ? .propose : name == "mcpMonitor" ? .write : .read
        return (AnyView(MCPBuilder(declared: entries, executable: "/Applications/Daymark.app/Contents/MacOS/daymarkctl",
                                   preset: role, grant: grant, preview: name == "mcpJSON", copy: { _ in false })), .zero)
    }
}
#endif
