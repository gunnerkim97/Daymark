import SwiftUI
import DaymarkCore

struct AgentHookCard: View {
    @State private var showing = false

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: "terminal").font(.system(size: 19)).foregroundStyle(.iris).frame(width: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text("Work started in Terminal").font(.system(size: 15, weight: .semibold))
                Text("Follow individual coding sessions in Runs.").foregroundStyle(.mutedInk)
                TagFlow(gap: 5) {
                    ForEach(AgentHookProvider.allCases, id: \.self) { provider in
                        InfoTag(provider.label, color: .iris, dense: true)
                    }
                }
            }
            Spacer(minLength: 0)
            Button("Set up hooks…") { showing = true }.fixedSize()
        }.panel().sheet(isPresented: $showing) { AgentHookSetup() }
    }
}

/// Produces a copyable snippet only. Never inspect the host's existing settings.
struct AgentHookSetup: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var provider: AgentHookProvider = .geminiCLI
    @State private var selected: UUID?
    @State private var choosing = false
    @State private var copied = false
    @State private var failed = false
    private let executable: String
    private let found: Bool

    init(previewExecutable: String? = nil) {
        let path = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/daymarkctl").path
        executable = previewExecutable ?? path
        found = previewExecutable != nil || FileManager.default.isExecutableFile(atPath: path)
    }

    private var task: WorkItem? {
        guard let selected, model.enabled(.tasks) else { return nil }
        return model.dependencies.items[selected]
    }

    var body: some View {
        let config = Result { try provider.template(executable: executable, taskID: selected) }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Terminal activity", systemImage: "terminal").font(.title2.bold())
                Spacer()
                InfoTag("Optional", symbol: "hand.raised", color: .iris)
            }
            Picker("Coding tool", selection: $provider) {
                ForEach(AgentHookProvider.allCases, id: \.self) { Text($0.label) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 7) {
                Text("Task").fontWeight(.medium)
                Spacer(minLength: 8)
                if model.enabled(.tasks) {
                    Button {
                        choosing = true
                    } label: {
                        Text(task?.title ?? (selected == nil ? "No task selected" : "Select a different task"))
                            .lineLimit(1).truncationMode(.middle)
                    }.popover(isPresented: $choosing) {
                        MeetingTaskChooser(excluding: [], selected: selected) {
                            selected = $0.id
                            choosing = false
                        }
                    }
                }
                if selected != nil { IconButton("Clear task", "xmark") { selected = nil } }
                else if !model.enabled(.tasks) { Text("Unassigned").foregroundStyle(.mutedInk) }
            }
            if selected != nil {
                Label("All sessions using this snippet will be linked to the selected task.", systemImage: "link")
                    .foregroundStyle(.amber).font(.callout)
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Project file").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(provider.settingsPath).font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.iris).textSelection(.enabled)
                }
                Text("Review the JSON. Merge only Daymark’s handlers into the project’s existing hooks. Keep the file local, then restart the coding tool.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                switch config {
                case .success(let json):
                    ScrollView([.horizontal, .vertical]) {
                        Text(verbatim: json).font(.system(size: 12, design: .monospaced))
                            .fixedSize().textSelection(.enabled).padding(11)
                    }.frame(maxWidth: .infinity, minHeight: 116, maxHeight: 142, alignment: .topLeading)
                        .background(.wash, in: RoundedRectangle(cornerRadius: 9))
                case .failure(let error):
                    Text(error.localizedDescription).foregroundStyle(.coral)
                }
            }
            if !found || executable.contains("/AppTranslocation/") || executable.hasPrefix("/Volumes/") {
                Label("Open a permanent copy of Daymark in Applications before copying this setup.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            } else {
                Label("Daymark keeps short activity labels and reported usage. It discards prompts, command text and file contents.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                if failed { Text("Copy failed. Select the JSON above.").foregroundStyle(.coral) }
                else if copied { Label("Copied", systemImage: "checkmark.circle.fill").foregroundStyle(.good) }
                else { Text("No settings will be changed.").foregroundStyle(.mutedInk).font(.callout) }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                if case .success(let json) = config {
                    Button("Copy JSON", systemImage: "doc.on.doc") {
                        let board = NSPasteboard.general
                        board.clearContents()
                        copied = board.setString(json, forType: .string)
                        failed = !copied
                    }.buttonStyle(.borderedProminent)
                        .disabled(!found || executable.contains("/AppTranslocation/") || executable.hasPrefix("/Volumes/")
                            || (selected != nil && task == nil))
                }
            }
        }.padding(22).frame(width: 548).foregroundStyle(.ink)
            .onChange(of: provider) { _, _ in copied = false; failed = false }
            .onChange(of: selected) { _, _ in copied = false; failed = false }
    }
}
