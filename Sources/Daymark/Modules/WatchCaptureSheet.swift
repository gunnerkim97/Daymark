import AppKit
import DaymarkCore
import SwiftUI
import UniformTypeIdentifiers

struct WatchCaptureSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let entry: WatchEntry?
    @State private var library = false
    @State private var search = ""
    @State private var showChanges = true
    @State private var preview: WatchPreview?
    @State private var busy = false
    @State private var message: String?

    private var same: Bool { preview?.identical == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(entry == nil ? "Save a baseline" : "Compare versions").font(.title2.weight(.semibold))
                Spacer()
                if preview == nil && entry == nil && model.enabled(.library) {
                    Picker("Source", selection: $library) {
                        Text("File").tag(false)
                        Text("Library").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 176)
                        .onChange(of: library) { _, _ in message = nil }
                }
            }
            if let preview { review(preview) }
            else if busy { ProgressView("Reading selected text").frame(maxWidth: .infinity, maxHeight: .infinity) }
            else if let id = entry?.noteID {
                EmptyPanel("Check the saved note", symbol: "books.vertical",
                           message: "Preview the current Library text before adding it to this history.")
                HStack {
                    Spacer()
                    Button("Check again") { load(.library(id)) }
                    Spacer()
                }
            } else if library {
                WatchNotePicker(search: $search) { load(.library($0)) }
            } else { filePicker }
            if let message { WatchWarning(message: message) }
            Label("Selected copies stay in this workspace and its full backups. Remove a watch to delete its local copies. No file path or background access is saved.",
                  systemImage: "lock")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Divider()
            HStack {
                if preview != nil && entry?.noteID == nil {
                    Button("Choose another") { preview = nil; message = nil }
                }
                Spacer()
                Button(same ? "Done" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let preview, !same {
                    Button(entry == nil ? "Save baseline" : "Save version") { save(preview) }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
            }
        }.padding(21).frame(width: 530, height: 476).disabled(busy)
            .interactiveDismissDisabled(busy)
            .task { if let id = entry?.noteID, preview == nil { load(.library(id)) } }
            .onChange(of: model.revision) { _, _ in
                if let id = preview?.copy.capture.noteID, !model.watchAllowsNote(id) { dismiss() }
            }
    }

    private var filePicker: some View {
        VStack(spacing: 13) {
            Image(systemName: "doc.text").font(.system(size: 28)).foregroundStyle(.watchInk)
            if let entry {
                Text("Next version of \(entry.fileName ?? "this file")").font(.headline)
                    .lineLimit(2).multilineTextAlignment(.center)
            } else {
                Text("Choose a brief on this Mac").font(.headline)
            }
            Text("UTF-8 text or Markdown up to 256 KiB and 2,000 lines.")
                .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
            Button("Choose file…", systemImage: "folder", action: choose)
                .buttonStyle(WatchPrimary())
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.paper, in: RoundedRectangle(cornerRadius: 13))
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.allowedContentTypes = ["txt", "md", "markdown"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "Preview"
        panel.begin { result in
            if result == .OK, let url = panel.url { load(.file(url)) }
        }
    }

    private func review(_ preview: WatchPreview) -> some View {
        let item = preview.copy.capture
        let count = preview.copy.changes.count
        return VStack(alignment: .leading, spacing: 9) {
            if let old = preview.previous {
                HStack {
                    Text("From v\(entry?.versions.count ?? 1)").foregroundStyle(.mutedInk).monospacedDigit()
                    if !old.title.utf8.elementsEqual(item.title.utf8) {
                        Text(verbatim: old.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    InfoTag(same ? "Unchanged" : (count == 1 ? "1 change" : "\(count) changes"),
                            color: same ? .mutedInk : .watchInk)
                }
            }
            Text(verbatim: item.title).font(.headline).lineLimit(2).help(item.title)
            TagFlow {
                InfoTag(preview.lines == 1 ? "1 line" : "\(preview.lines) lines", color: .tide)
                InfoTag("\(item.body.utf8.count.formatted()) bytes", color: .mutedInk)
                InfoTag("SHA-256  \(item.bodyHash.prefix(12))", color: .mutedInk)
                if item.body.hasPrefix("\u{feff}") { InfoTag("UTF-8 BOM", color: .amber) }
            }
            if preview.previous != nil && !same {
                HStack {
                    Picker("Preview", selection: $showChanges) {
                        Text("Changes").tag(true)
                        Text("Full text").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).frame(width: 175)
                    Spacer()
                }
            }
            if preview.noCommonLines {
                Label("No matching lines. Check that you chose the right file.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.amber)
            }
            if same {
                Text("No changes to save. The existing version will stay in place.")
                    .foregroundStyle(.mutedInk).frame(maxHeight: .infinity)
            } else if showChanges && preview.previous != nil {
                WatchChangePreview(preview: preview)
            } else if item.body.isEmpty {
                Label("The selected copy has no text.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber).frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    Text(verbatim: item.body).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }.background(.paper, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private func load(_ input: WatchInput) {
        guard !busy else { return }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                let existing = entry
                let next = try await model.watchJob { try $0.prepare(input, for: existing) }
                if let id = next.copy.capture.noteID, !model.watchAllowsNote(id) { dismiss(); return }
                showChanges = true
                preview = next
            } catch { message = error.localizedDescription }
        }
    }

    private func save(_ preview: WatchPreview) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let saved = try await model.watchJob { try $0.capture(preview) }
                dismiss()
                model.reload()
                model.openWatch(saved, version: saved.versions.last)
            } catch {
                message = error.localizedDescription
                self.preview = nil
                model.reload()
            }
        }
    }
}

/// The persisted copy is still a proposal here. These rows use precisely the
/// same immutable change map that the person will review after saving.
private struct WatchChangePreview: View {
    let preview: WatchPreview

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(preview.copy.changes.indices, id: \.self) { index in
                    let change = preview.copy.changes[index]
                    HStack {
                        InfoTag(change.label, symbol: change.kind.symbol, color: change.kind.tint, dense: true)
                        if change.repeated { InfoTag("Repeated line", color: .amber, dense: true) }
                        Spacer()
                        Text((index + 1).formatted()).foregroundStyle(.mutedInk).monospacedDigit()
                    }
                    if change.kind == .title {
                        line(nil, text: preview.previous?.title ?? "", earlier: true)
                        line(nil, text: preview.copy.capture.title, earlier: false)
                    } else if let endings = change.endings {
                        Text("\(endings.count) line endings differ.").foregroundStyle(.mutedInk)
                    } else {
                        if let left = change.left {
                            let item = preview.beforeLines[left]
                            line(item.number, text: item.text, earlier: true)
                        }
                        if let right = change.right {
                            let item = preview.afterLines[right]
                            line(item.number, text: item.text, earlier: false)
                        }
                    }
                    if index + 1 < preview.copy.changes.count { Divider() }
                }
            }.padding(12)
        }.background(.paper, in: RoundedRectangle(cornerRadius: 10))
    }

    private func line(_ number: Int?, text: String, earlier: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: earlier ? "minus" : "plus")
                .foregroundStyle(earlier ? .coral : .watchInk).frame(width: 12)
            if let number {
                Text(number.formatted()).monospacedDigit().foregroundStyle(.mutedInk).frame(width: 36, alignment: .trailing)
            }
            Text(verbatim: text.isEmpty ? "Blank line" : text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityLabel("\(earlier ? "Before" : "After")   \(text)")
    }
}

private struct WatchNotePicker: View {
    @EnvironmentObject private var model: Workspace
    @Binding var search: String
    let select: (UUID) -> Void
    @State private var rows: [Note]?
    @State private var stamp: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WatchSearch(text: $search, prompt: "Find a note by title")
            if let rows, stamp == model.revision {
                let matching = rows.filter { search.isEmpty || $0.title.localizedStandardContains(search) }
                if matching.isEmpty {
                    EmptyPanel("No matching notes", symbol: "books.vertical",
                               message: "Choose an ordinary note or text source. Private, generated and oversized notes are hidden.")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(matching) { note in
                                Button { select(note.id) } label: {
                                    HStack(spacing: 8) {
                                        Text(verbatim: note.title.isEmpty ? "Untitled note" : note.title)
                                            .lineLimit(1).truncationMode(.middle)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                        Text(note.updatedAt.formatted(.dateTime.month().day().year())).foregroundStyle(.mutedInk)
                                            .monospacedDigit().frame(width: 127, alignment: .trailing)
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                    }.padding(.vertical, 10).contentShape(Rectangle())
                                }.buttonStyle(.plain).help("Preview a copy of \(note.title)")
                                Divider()
                            }
                        }.padding(.horizontal, 5)
                    }
                }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: model.revision) {
            let generation = model.revision
            guard let policy = model.watchPolicy, model.enabled(.library) else { rows = []; stamp = generation; return }
            let notes = model.items(Note.self)
            let tasks = model.enabled(.tasks) ? model.tasks : []
            let job = Task.detached(priority: .userInitiated) {
                let work = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                return notes.filter {
                    !Task.isCancelled && policy.note($0, assigned: $0.taskID.flatMap { work[$0] })
                }
            }
            let allowed = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { rows = allowed; stamp = generation }
        }
    }
}

extension Workspace {
    func watchAllowsNote(_ id: UUID) -> Bool {
        guard enabled(.library), let note = item(Note.self, id: id), let policy = watchPolicy else { return false }
        return policy.note(note, assigned: note.taskID.flatMap { item(WorkItem.self, id: $0) })
    }
}

struct WatchWarning: View {
    let message: String
    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .foregroundStyle(.coral).font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
