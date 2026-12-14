import SwiftUI
import DaymarkCore
import AppKit

struct MemoryImportForm: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.dismiss) private var dismiss
    var previous: MemoryFile?
    @State private var project: UUID?
    @State private var plan: MemoryImport?
    @State private var checked = Set<UUID>()
    @State private var collection: MemoryCollectionSession?
    @State private var preview: UUID?
    @State private var failure: String?
    @State private var busy = false
    private var allowed: Bool { model.memoryPolicy?.providers.contains(.documents) == true }

    var body: some View {
        if let collection {
            MemoryCollectionSheet(session: collection)
        } else {
            individual
        }
    }

    private var individual: some View {
        MemorySheetFrame(previous == nil ? "Import text and code" : "Replace imported copy", busy: busy, error: failure) {
            if !allowed {
                MemoryNotice("Select Imported files in Memory settings to index text, code and repository folders.", symbol: "hand.raised", color: .memoryInk)
            } else {
                Text("Daymark saves a copy of the checked files. It won’t follow future edits or retain folder access. Check for sensitive information before importing.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if let previous {
                    Text(previous.name).fontWeight(.medium)
                    Text("Replacing saved text rechecks claims and removes this copy from any saved folder. The original file on disk stays unchanged.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                } else {
                    MemoryProjectPicker(selected: $project)
                }
                if previous == nil && plan == nil {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            Button { choose() } label: {
                                Label("Choose files or folders…", systemImage: "doc.on.doc")
                                    .frame(width: 182, alignment: .leading)
                            }
                            Text("Keep each copy separate.")
                        }
                        Divider()
                        HStack(spacing: 12) {
                            Button {
                                collection = MemoryCollectionSession(nil, project: project, revision: model.revision)
                            } label: {
                                Label("Save a folder…", systemImage: "folder.badge.plus")
                                    .frame(width: 182, alignment: .leading)
                            }
                            Text("Compare changes later in Sources → Folders.")
                        }
                    }.font(.callout).fixedSize(horizontal: false, vertical: true).panel(padding: 13)
                } else {
                    HStack {
                        Button(previous == nil ? "Choose files or folders…" : "Choose replacement…", systemImage: "folder") { choose() }
                        Spacer()
                        if let plan { Text("\(plan.items.count) available").font(.callout).monospacedDigit() }
                    }
                }
                if let plan {
                    files(plan)
                } else {
                    MemoryNotice("Choose UTF-8 text or source files up to 2 MB each. A batch can hold up to 120 files or 6 MB. Hidden files, symbolic links, common build folders and likely secrets are skipped.", symbol: "info.circle", color: .memoryInk)
                }
            }
        } actions: {
            Button("Cancel") { dismiss() }
            Spacer()
            if allowed {
                Text("\(checked.count) selected").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                Button(previous == nil ? "Import selected" : "Replace copy") { save() }
                    .disabled(checked.isEmpty).buttonStyle(.borderedProminent)
            } else { Button("Settings") { desk.panel = .settings } }
        }
        .onAppear { project = previous == nil ? desk.project : previous?.projectID }
    }

    @ViewBuilder private func files(_ plan: MemoryImport) -> some View {
        if plan.stoppedAtLimit { MemoryNotice("The preview reached its limit. Select a smaller folder to see any remaining files.") }
        if plan.skipped > 0 {
            Text("\(plan.skipped) skipped during inspection").font(.callout).foregroundStyle(.mutedInk)
        }
        if plan.items.isEmpty {
            EmptyPanel("No eligible text", symbol: "doc", message: "Choose a small UTF-8 text file or a folder of source code.")
                .frame(minHeight: 90)
        } else {
            if previous == nil {
                HStack {
                    Button("Select all") { checked = Set(plan.items.map(\.id)) }
                    Button("Clear") { checked = [] }
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: Int64(plan.items.filter { checked.contains($0.id) }.reduce(0) { $0 + $1.bytes }), countStyle: .file))
                        .font(.callout).monospacedDigit()
                }
            }
            LazyVStack(alignment: .leading, spacing: 11) {
                ForEach(plan.items) { item in
                    Divider()
                    HStack(spacing: 10) {
                        Toggle(isOn: Binding(get: { checked.contains(item.id) }, set: { enabled in
                            if enabled { checked.insert(item.id) } else { checked.remove(item.id) }
                        })) { Text(item.name).lineLimit(3).truncationMode(.middle) }.help(item.name)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: Int64(item.bytes), countStyle: .file))
                            .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                            .frame(width: 74, alignment: .trailing)
                        Button(preview == item.id ? "Hide" : "Preview") { preview = preview == item.id ? nil : item.id }
                            .frame(width: 70, alignment: .trailing)
                    }
                    if preview == item.id { MemoryPagedText(value: item.text).id(item.id) }
                }
            }
        }
    }

    private func choose() {
        guard !model.isPreview else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = previous == nil
        panel.canChooseDirectories = previous == nil
        panel.canChooseFiles = true
        panel.resolvesAliases = false
        panel.prompt = "Preview"
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        plan = nil
        preview = nil
        checked = []
        failure = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                let value = try await Task.detached(priority: .userInitiated) { try MemoryImport(urls: urls) }.value
                plan = value
                if value.items.count == 1 { preview = value.items.first?.id }
            } catch { failure = error.localizedDescription }
        }
    }

    private func save() {
        guard let plan else { return }
        let scope = project, ids = checked, replacing = previous
        busy = true
        Task {
            defer { busy = false }
            do {
                let count = try await model.memoryJob {
                    try $0.importDocuments(plan, selected: ids, project: scope, replacing: replacing).count
                }
                guard count > 0 else { throw DaymarkError("This project already has a copy of the selected text. No changes were made.") }
                model.reload()
                if replacing == nil { desk.project = scope }
                dismiss()
                model.toast(replacing == nil ? "Imported \(count) of \(ids.count) files" : "Replaced copy")
            } catch { failure = error.localizedDescription }
        }
    }
}
