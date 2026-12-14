import SwiftUI
import DaymarkCore

/// Preview uses the same frozen data and Markdown renderer as the writer.
struct ArchiveFolderFiles: View {
    @Environment(\.dismiss) private var dismiss
    let review: ProjectFolderReview
    let back: () -> Void
    let location: () -> URL?
    let saved: (URL) -> Void
    @State private var included = Set<UUID>()
    @State private var showNotes = true
    @State private var preview: FolderPreview?
    @State private var working = false
    @State private var problem: String?

    private var notes: Bool { showNotes && !review.notes.isEmpty }
    private var fileCount: Int { 1 + review.groups.count + included.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Review project files").font(.title2.bold())
                Spacer()
                InfoTag("\(fileCount) files", symbol: "folder", color: .tide)
            }
            HStack(spacing: 8) {
                InfoTag("Index.md", symbol: "doc.text", color: .mutedInk)
                InfoTag(review.taskCount == 1 ? "1 task" : "\(review.taskCount) tasks", symbol: "checklist")
                if review.withCompleted { InfoTag("Completed work", symbol: "checkmark", color: .good) }
                if review.withTaskNotes { InfoTag("Task notes", symbol: "text.alignleft", color: .iris) }
            }
            if review.notes.isEmpty {
                Text("Project files").font(.headline)
            } else {
                Picker("Review files", selection: $showNotes) {
                    Text("Project files (\(review.groups.count))").tag(false)
                    Text("Linked notes (\(included.count) of \(review.notes.count))").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
            }
            if notes {
                Text("Choose any linked notes to include. Each file contains the full text, tags and source address, even for notes linked to other tasks.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    if notes { noteRows } else { projectRows }
                }.padding(.trailing, 4)
            }.frame(height: 196).panel(padding: 10)
            if let problem {
                Text(problem).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            } else {
                Label("Save readable files in a new folder. Keep them private.", systemImage: "lock")
                    .foregroundStyle(.mutedInk).font(.callout)
            }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Back", action: back)
                Button("Choose location…", action: save).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 548).disabled(working).interactiveDismissDisabled(working)
            .sheet(item: $preview) { item in
                FolderPreviewView(preview: item)
            }
    }

    private var projectRows: some View {
        ForEach(review.groups) { group in
            HStack {
                FolderProjectLabel(group: group)
                Spacer()
                let count = group.openCount + group.completedCount
                Text(count == 1 ? "1 task" : "\(count) tasks").monospacedDigit().foregroundStyle(.mutedInk)
                previewButton(group.title) {
                    let selection = included
                    render { try review.markdown(for: group, including: selection) }
                }
            }.frame(height: 34)
        }
    }

    private var noteRows: some View {
        ForEach(review.notes) { entry in
            HStack {
                Toggle(isOn: Binding(get: { included.contains(entry.id) }, set: { value in
                    if value { included.insert(entry.id) } else { included.remove(entry.id) }
                    problem = nil
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(entry.title).lineLimit(1).help(entry.title)
                            if let state = entry.decisionState {
                                InfoTag(state.rawValue.capitalized, color: state == .current ? .good : .amber, dense: true)
                                    .fixedSize().help("Decision status when this folder was prepared")
                            }
                            if entry.shared {
                                InfoTag("Outside selection", symbol: "link", color: .amber, dense: true)
                                    .fixedSize()
                                    .help("This note also links to work outside the export.")
                            }
                        }
                        HStack(spacing: 5) {
                            Image(systemName: "checklist").accessibilityHidden(true)
                            Text(entry.firstTask).lineLimit(1)
                            if entry.taskCount > 1 { Text("+\(entry.taskCount - 1)").fixedSize() }
                        }.font(.callout).foregroundStyle(.mutedInk)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.toggleStyle(.checkbox)
                previewButton(entry.title) { render { review.markdown(for: entry) } }
            }.frame(height: 44)
        }
    }

    private func previewButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button("Preview", action: action).controlSize(.small).accessibilityLabel("Preview \(title)")
    }

    private func render(_ build: @escaping @Sendable () throws -> String) {
        guard !working else { return }
        problem = nil
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let markdown = try await Task.detached(priority: .userInitiated, operation: build).value
                preview = FolderPreview(text: markdown)
            } catch { problem = error.localizedDescription }
        }
    }

    private func save() {
        guard !working, let parent = location() else { return }
        let plan = review, selected = included
        problem = nil
        working = true
        Task { @MainActor in
            defer { working = false }
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try plan.write(to: parent, including: selected)
                }.value
                saved(url)
            } catch { problem = error.localizedDescription }
        }
    }
}

private struct FolderPreview: Identifiable {
    let id = UUID()
    let text: String
}

private struct FolderPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    let preview: FolderPreview
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Markdown preview").font(.headline)
            FolderPreviewText(text: preview.text).frame(height: 335)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 516)
    }
}

/// Avoid rich text interpretation or loading attachments from workspace text.
private struct FolderPreviewText: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isRichText = false
            view.isAutomaticLinkDetectionEnabled = false
            view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            view.textContainerInset = NSSize(width: 9, height: 12)
            view.string = text
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {}
}
