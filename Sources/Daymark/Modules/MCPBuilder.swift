import SwiftUI
import DaymarkCore

private extension MCPPreset {
    var title: String {
        switch self {
        case .planner: return "Planner"
        case .research: return "Research"
        case .memory: return "Memory"
        case .monitor: return "Monitor"
        case .all: return "All tools"
        }
    }
    var symbol: String {
        switch self {
        case .planner: return "calendar"
        case .research: return "books.vertical"
        case .memory: return "point.3.connected.trianglepath.dotted"
        case .monitor: return "waveform"
        case .all: return "square.grid.2x2"
        }
    }
    var tint: Color {
        switch self {
        case .planner: return .brand
        case .research: return .tide
        case .memory: return .tide
        case .monitor: return .iris
        case .all: return .amber
        }
    }
    var exposure: String {
        switch self {
        case .planner: return "Schedules, projects and tasks across the workspace. Task details can include private notes and checklists."
        case .research: return "Full Library notes, linked sources, questions and citations. Connections can reveal task and project names."
        case .memory: return "Source-backed briefings and memory search. Access follows the source and project choices in Memory."
        case .monitor: return "Worker reports, usage and connection history. Summaries can contain private text and linked task IDs."
        case .all: return "All available commands for this access level. Includes private tasks, notes, prompt text, agent replies and proposals."
        }
    }
}

private extension MCPTool.Access {
    var title: String {
        switch self {
        case .read: return "Read"
        case .proposal: return "Draft"
        case .write: return "Write"
        case .model: return "Model"
        }
    }
    var tint: Color {
        switch self {
        case .read: return .tide
        case .proposal: return .iris
        case .write: return .amber
        case .model: return .coral
        }
    }
}

struct MCPBuilder: View {
    static let width: CGFloat = 566
    static let height: CGFloat = 500
    @Environment(\.dismiss) private var dismiss
    let declared: [MCPTool]
    let executable: String
    let copy: ((String) -> Bool)?
    @State private var preset: MCPPreset
    @State private var grant: MCPGrant
    @State private var excluded: Set<String> = []
    @State private var query = ""
    @State private var preview: Bool
    @State private var copied: Bool?
    @FocusState private var searching: Bool

    init(declared: [MCPTool], executable: String, preset: MCPPreset = .planner,
         grant: MCPGrant = .read, preview: Bool = false, copy: ((String) -> Bool)? = nil) {
        self.declared = declared
        self.executable = executable
        self.copy = copy
        _preset = State(initialValue: preset)
        _grant = State(initialValue: grant)
        _preview = State(initialValue: preview)
    }

    private var catalog: MCPToolCatalog { MCPToolCatalog(declared, preset: preset, grant: grant) }
    private var selected: Set<String> { Set(catalog.tools.map(\.name)).subtracting(excluded) }
    private var direct: Bool { catalog.tools.contains { $0.access == .write && !excluded.contains($0.name) } }
    private var drafts: Bool { catalog.tools.contains { $0.access == .proposal && !excluded.contains($0.name) } }
    private var config: String? { try? catalog.configuration(executable: executable, selected: selected) }
    private var matches: [MCPTool] {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = catalog.tools.filter { input.isEmpty || $0.name.localizedStandardContains(input) ||
            $0.description.localizedStandardContains(input) || $0.access.title.localizedStandardContains(input) }
        // Place drafts beside their read-only preview and all new grants
        // ahead of the larger read list. Protocol ordering stays alphabetical.
        let actions = visible.filter { $0.access != .read }
        let reads = visible.filter { $0.access == .read }
        guard grant == .propose else { return actions + reads }
        return actions + reads.filter { $0.name == "daymark_proposal_preview" } +
            reads.filter { $0.name != "daymark_proposal_preview" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("MCP tools").font(.system(size: 18, weight: .semibold))
                InfoTag("\(selected.count) of \(catalog.tools.count) selected",
                        symbol: selected.isEmpty ? "exclamationmark.circle" : "checkmark",
                        color: selected.isEmpty ? .amber : .tide)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 8) {
                ForEach(MCPPreset.allCases, id: \.self) { option in presetButton(option) }
            }
            Text(preset.exposure).font(.callout).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 30, alignment: .topLeading)
            HStack {
                Text("Access").fontWeight(.medium)
                Picker("Access", selection: $grant) {
                    Text("Read only").tag(MCPGrant.read)
                    Text("Propose").tag(MCPGrant.propose)
                    Text("Write").tag(MCPGrant.write)
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Button(preview ? "Edit selection" : "Preview JSON", systemImage: preview ? "checklist" : "curlybraces") {
                    preview.toggle()
                }.disabled(config == nil && !preview)
            }
            if preview {
                configuration
            } else {
                tools
            }
            HStack(spacing: 16) {
                footer.frame(maxWidth: .infinity, alignment: .leading)
                Button("Copy config", systemImage: "doc.on.doc") {
                    if let copy, let config { copied = copy(config) }
                }.buttonStyle(.borderedProminent).disabled(config == nil || copy == nil)
            }.frame(minHeight: 33)
        }
        .padding(18).frame(width: Self.width, height: Self.height).background(.canvas)
        .onChange(of: grant) { query = ""; copied = nil }
        .onChange(of: excluded) { copied = nil }
        .onChange(of: preset) { copied = nil }
    }

    private func presetButton(_ choice: MCPPreset) -> some View {
        let active = preset == choice
        return Button {
            guard !active else { return }
            preset = choice
            grant = .read
            query = ""
            preview = false
        } label: {
            HStack(spacing: 7) {
                Image(systemName: choice.symbol).foregroundStyle(choice.tint)
                Text(choice.title).fontWeight(.medium)
                if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(choice.tint).font(.caption) }
            }.frame(maxWidth: .infinity).frame(height: 39)
                .background(active ? choice.tint.opacity(0.1) : Color.paper, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? choice.tint : Color.line, lineWidth: 1))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            .help("Switch to " + choice.title + " with read-only access")
    }

    @ViewBuilder private var tools: some View {
        let visible = matches
        HStack(spacing: 8) {
            Button {
                searching = true
            } label: {
                Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
            }.buttonStyle(.plain).keyboardShortcut("f").help("Filter tools").accessibilityLabel("Filter tools")
            TextField("Filter tool names and descriptions", text: $query).textFieldStyle(.plain)
                .focused($searching)
            if !query.isEmpty {
                IconButton("Clear filter", "xmark.circle.fill") { query = "" }
            }
            Button(query.isEmpty ? "Select all" : "Select matches") {
                excluded.subtract(visible.map(\.name))
            }.disabled(!visible.contains { excluded.contains($0.name) })
            Button(query.isEmpty ? "Clear all" : "Clear matches") {
                excluded.formUnion(visible.map(\.name))
            }.disabled(!visible.contains { !excluded.contains($0.name) })
        }.padding(.horizontal, 10).frame(height: 33).background(.paper, in: RoundedRectangle(cornerRadius: 9))
        if visible.isEmpty {
            EmptyPanel("No matching tools", symbol: "magnifyingglass", message: "Try another word or clear the filter.")
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(visible) { tool in
                        Toggle(isOn: Binding(get: { !excluded.contains(tool.name) }, set: { enabled in
                            if enabled { excluded.remove(tool.name) } else { excluded.insert(tool.name) }
                        })) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(tool.name).font(.system(size: 12, weight: .medium, design: .monospaced))
                                    Spacer()
                                    InfoTag(tool.access.title, color: tool.access.tint, dense: true)
                                }
                                Text(tool.description).font(.callout).foregroundStyle(.mutedInk)
                                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                            }.contentShape(Rectangle())
                        }.toggleStyle(.checkbox).padding(.horizontal, 13).padding(.vertical, 8).frame(minHeight: 71)
                        if tool.id != visible.last?.id { Divider().padding(.leading, 38) }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.paper, in: RoundedRectangle(cornerRadius: 11)).clipShape(RoundedRectangle(cornerRadius: 11))
                .id(preset.rawValue + grant.rawValue + query)
        }
    }

    @ViewBuilder private var configuration: some View {
        if let config {
            ScrollView {
                Text(verbatim: config).font(.custom("Menlo", size: 11)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(11)
            }.background(.paper, in: RoundedRectangle(cornerRadius: 11))
            Text("Replace the daymark entry in your client’s mcpServers settings. Restart the server to use this selection.")
                .font(.callout).foregroundStyle(.mutedInk)
        } else {
            EmptyPanel("No tools selected", symbol: "checklist", message: "Choose Edit selection to include a tool.")
        }
    }

    private var footer: some View {
        Group {
            if let copied {
                Label(copied ? "Configuration copied" : "Couldn’t copy the configuration",
                      systemImage: copied ? "checkmark.circle" : "exclamationmark.triangle")
                    .foregroundStyle(copied ? Color.good : Color.coral)
            } else if selected.isEmpty {
                Text("Choose at least one tool.").foregroundStyle(.amber)
            } else if preset == .memory {
                Label(drafts ? "Workers may suggest memories. You review each claim in Memory." :
                      "Read only. Only approved sources in your Memory scope are available.",
                      systemImage: drafts ? "tray" : "lock").foregroundStyle(Color.tide)
            } else if direct {
                Label(drafts ? "Selected tools can edit records directly and submit drafts for tasks, projects or notes." : "Selected tools can change records without a review step.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber)
            } else if drafts {
                Label("Drafts can include tasks, projects or notes. You approve changes in Daymark.", systemImage: "tray")
                    .foregroundStyle(.iris)
            } else {
                Label("Read only. Selected tools can reach matching records across the workspace.", systemImage: "lock")
                    .foregroundStyle(.mutedInk)
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
