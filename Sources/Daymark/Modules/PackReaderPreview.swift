import SwiftUI
import DaymarkCore
import UniformTypeIdentifiers

struct PackReaderPreview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let receipt: PackReceipt
    var canExport = true
    @State private var search = ""
    @State private var raw = false
    @State private var config: String?
    @State private var issue: String?
    @State private var copied = false
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(config == nil ? "Preview as reader" : "Connect the reader")
                    .font(.system(size: 18, weight: .semibold))
                Spacer()
                if config == nil {
                    Picker("Preview", selection: $raw) {
                        Text("Excerpts").tag(false)
                        Text("Exact JSON").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if let config {
                configuration(config)
            } else if let pack = try? receipt.reader(), let bytes = try? pack.encoded() {
                let found = pack.find(search)
                Text("Check the full text for sensitive details. This plain file contains every excerpt even when you search. A client can pass what it reads to a model.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if raw {
                    code(String(decoding: bytes, as: UTF8.self))
                } else {
                    HStack {
                        TextField("Search the reader", text: $search).textFieldStyle(.roundedBorder)
                        Text("\(found.count) of \(pack.entries.count)").font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                        if !search.isEmpty { Button("Clear") { search = "" } }
                    }
                    if found.isEmpty {
                        EmptyPanel("No matching excerpts", symbol: "magnifyingglass",
                                   message: "Search only looks at the text in this pack.")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                ForEach(found) { item in
                                    VStack(alignment: .leading, spacing: 9) {
                                        HStack {
                                            InfoTag(item.id, symbol: "text.quote", color: .iris)
                                            Spacer()
                                            Text("\(item.text.count) characters").foregroundStyle(.mutedInk).monospacedDigit()
                                        }
                                        Text(verbatim: item.text).lineSpacing(3)
                                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                                    }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                                }
                            }
                        }
                    }
                }
                if canExport && !raw && !search.isEmpty {
                    Text("Clear the search to save all excerpts.").foregroundStyle(.mutedInk).font(.callout)
                }
                HStack {
                    InfoTag("Read only", symbol: "lock", color: .good)
                    Text("\(bytes.count) bytes").font(.callout).foregroundStyle(.mutedInk)
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    if canExport {
                        Button("Save JSON…") { export(bytes) }.buttonStyle(.borderedProminent)
                            .disabled(saving || (!raw && !search.isEmpty))
                    }
                }
            } else {
                Text("This pack could not be opened.").foregroundStyle(.coral)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let issue { Text(issue).foregroundStyle(.coral).font(.callout).lineLimit(3) }
        }.padding(20).frame(width: 550, height: 490)
            .foregroundStyle(.ink).background(.canvas).tint(.brand)
    }

    private func code(_ text: String) -> some View {
        ScrollView {
            Text(verbatim: text).font(.system(size: 12, design: .monospaced)).lineSpacing(3)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }.panel(padding: 12)
    }

    @ViewBuilder private func configuration(_ text: String) -> some View {
        Label("Saved on this Mac", systemImage: "checkmark.circle").foregroundStyle(.good).font(.headline)
        Text("Add this server to a trusted MCP client. Check your client for other tools with broader access. This reader opens one file and checks its SHA-256 value at launch.")
            .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
        code(text)
        Text("Ask for references like [E1]. Keep the file in place while using this configuration. Relaunch the client after any change.")
            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("Back") { config = nil; copied = false }
            Spacer()
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(copied ? "Copied" : "Copy config") {
                guard !model.isPreview else { return }
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(text, forType: .string)
            }.buttonStyle(.borderedProminent)
        }
    }

    private func export(_ data: Data) {
        guard model.enabled(.packs), !model.isPreview, !saving else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Reading pack.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saving = true
        issue = nil
        Task {
            defer { saving = false }
            do {
                guard try model.db.get(PackReceipt.self, id: receipt.id)?.clips == receipt.clips else {
                    throw DaymarkError("Reopen the saved pack before exporting.")
                }
                let contents = try Self.configuration(file: url, executable: MCPInventory.executable, data: data)
                try await Task.detached(priority: .userInitiated) {
                    try data.write(to: url, options: .atomic)
                }.value
                config = contents
            } catch { issue = error.localizedDescription }
        }
    }

    nonisolated static func configuration(file: URL, executable: URL, data: Data) throws -> String {
        let digest = ReadingPack.fingerprint(data)
        let server: [String: Any] = ["command": executable.path, "args": ["pack-mcp", "--file", file.path, "--sha256", digest]]
        let object = ["mcpServers": ["reading-\(digest.prefix(10))": server]]
        return String(decoding: try JSONSerialization.data(withJSONObject: object,
                          options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]), as: UTF8.self)
    }
}
