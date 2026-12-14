import SwiftUI
import DaymarkCore

/// Read only the bundled CLI's public command descriptors. Inventory mode
/// exits before creating a database or starting a protocol session.
enum MCPInventory {
    static var executable: URL {
        (Bundle.main.executableURL ?? Bundle.main.bundleURL)
            .deletingLastPathComponent().appendingPathComponent("daymarkctl")
    }

    static func read() throws -> [MCPTool] {
        let failure = DaymarkError("Open an installed copy of Daymark with its matching daymarkctl tool.")
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw failure }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let command = Process()
        command.executableURL = executable
        // Include write descriptors so changing a picker never launches a second process.
        command.arguments = ["mcp", "--list-tools", "--write"]
        command.currentDirectoryURL = scratch
        command.environment = ["DAYMARK_DATABASE": scratch.appendingPathComponent("unused.sqlite").path]
        command.standardInput = FileHandle.nullDevice
        command.standardError = FileHandle.nullDevice
        let output = Pipe()
        command.standardOutput = output
        try command.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        command.waitUntilExit()
        guard command.terminationReason == .exit, command.terminationStatus == 0,
              let result = try? JSONDecoder().decode(MCPToolCatalog.self, from: data),
              result.grant == .write, result.preset == .all, !result.customized, !result.tools.isEmpty,
              Set(result.tools.map(\.name)).count == result.tools.count,
              !result.tools.contains(where: { $0.access == .model }) else { throw failure }
        return result.tools
    }
}

struct MCPAccessCard: View {
    @EnvironmentObject private var model: Workspace
    @State private var choose = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Agent access").font(.headline)
                InfoTag("MCP", symbol: "terminal", color: .iris)
            }
            Text("Choose which tools a client can call on this Mac. Start with a read-only set and review the exact names before copying the configuration.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Choose MCP tools…", systemImage: "slider.horizontal.3") { choose = true }
                if model.enabled(.agents) { Button("Open Agents") { model.go(.agents) } }
            }
            Label("Only connect clients you trust. A client can send data to a model. Hiding a module in Daymark leaves tool access unchanged.",
                  systemImage: "lock").font(.callout).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .sheet(isPresented: $choose) { MCPToolLoader() }
    }
}

struct MCPToolLoader: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: Workspace
    @State private var entries: [MCPTool]?
    @State private var issue: String?
    var body: some View {
        Group {
            if let entries {
                MCPBuilder(declared: entries, executable: MCPInventory.executable.path,
                           copy: model.isPreview ? nil : { value in
                    guard !model.isPreview else { return false }
                    NSPasteboard.general.clearContents()
                    return NSPasteboard.general.setString(value, forType: .string)
                })
            } else if let issue {
                VStack {
                    EmptyPanel("Couldn’t read the tool list", symbol: "exclamationmark.triangle", message: issue)
                    Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                }.padding(22)
            } else {
                ProgressView("Reading tool names…")
            }
        }
        .frame(width: MCPBuilder.width, height: MCPBuilder.height)
        .task {
            do {
                let tools = try await Task.detached(priority: .userInitiated) { try MCPInventory.read() }.value
                if !Task.isCancelled { entries = tools }
            } catch { issue = error.localizedDescription }
        }
    }
}
