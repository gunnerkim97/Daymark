import SwiftUI
import DaymarkCore

struct BatchEditRow: View {
    @EnvironmentObject private var model: Workspace
    let row: BatchRow
    let plan: BatchPlan
    let cancel: () -> Void
    let save: (BatchPlan) -> Void

    private struct Draft: Equatable, Sendable {
        var source: String
        var shortcuts: Bool
        var projectID: UUID?
        var steps: String
        let line: Int

        func apply(to plan: BatchPlan) throws -> BatchPlan {
            try plan.editing(line: line, title: source, shortcuts: shortcuts, projectID: projectID, checklist: steps)
        }
    }
    @State private var draft: Draft
    @State private var preview: BatchRow?
    @State private var issue: String?
    @FocusState private var focused: Bool

    init(row: BatchRow, plan: BatchPlan, cancel: @escaping () -> Void, save: @escaping (BatchPlan) -> Void) {
        self.row = row
        self.plan = plan
        self.cancel = cancel
        self.save = save
        let checklist = row.steps.map { ($0.isDone ? "[x] " : "[ ] ") + $0.title }.joined(separator: "\n")
        _draft = State(initialValue: Draft(source: row.source, shortcuts: row.shortcuts,
                                           projectID: row.defaultProjectID, steps: checklist, line: row.line))
        _preview = State(initialValue: row)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Edit task").font(.title2.weight(.semibold))
                Spacer()
                InfoTag("Line \(row.line)", color: .mutedInk)
            }
            VStack(alignment: .leading, spacing: 12) {
                TextField("Task and shortcuts", text: $draft.source, axis: .vertical)
                    .font(.system(size: 15)).textFieldStyle(.plain)
                    .lineLimit(1...3).fixedSize(horizontal: false, vertical: true).focused($focused)
                Divider()
                HStack {
                    Toggle("Read shortcuts", isOn: $draft.shortcuts)
                    Spacer()
                    if let name = preview?.namedProject {
                        InfoTag("+\(name)", symbol: "folder", color: .iris, dense: true)
                    }
                }
                if preview?.namedProject != nil {
                    Text("Remove the +project shortcut to choose a project here.")
                        .font(.callout).foregroundStyle(.mutedInk)
                } else {
                    BatchProjectPicker(projectID: $draft.projectID)
                }
            }.panel(padding: 15)
            VStack(alignment: .leading, spacing: 8) {
                Label("Checklist", systemImage: "checklist").fontWeight(.medium)
                TextEditor(text: $draft.steps).scrollContentBackground(.hidden).lineSpacing(4)
                    .accessibilityLabel("Checklist steps")
                    .overlay(alignment: .topLeading) {
                        if draft.steps.isEmpty {
                            Text("One step per line. Start with [x] for a finished step.")
                                .foregroundStyle(.mutedInk).padding(.horizontal, 4).allowsHitTesting(false)
                        }
                    }
            }.panel(padding: 15)
            if let issue {
                BatchWarning(issue: issue)
            } else if let preview {
                previewCard(preview)
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Update preview") {
                    do { save(try draft.apply(to: plan)) }
                    catch { issue = error.localizedDescription }
                }
                .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                .help("Update preview (⌘Return)")
                .disabled(draft.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear { focused = true }
        .task(id: draft) {
            let current = draft, original = plan
            do {
                try await Task.sleep(for: .milliseconds(100))
                let refreshed = try await Task.detached(priority: .userInitiated) { try current.apply(to: original) }.value
                guard !Task.isCancelled else { return }
                issue = nil
                preview = refreshed.rows.first { $0.line == current.line }
            } catch {
                guard !Task.isCancelled else { return }
                issue = error.localizedDescription
            }
        }
    }

    private func previewCard(_ preview: BatchRow) -> some View {
        let tint = preview.projectID.flatMap { model.item(Project.self, id: $0) }.map { Color.project($0.tint) } ?? .iris
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: preview.title).font(.headline).lineLimit(2).help(preview.title)
                Spacer()
                InfoTag(preview.parsed ? "Shortcuts" : "As written", color: preview.parsed ? .brand : .mutedInk, dense: true)
            }
            BatchTags(row: preview, tint: tint)
            if let problem = preview.problem { BatchWarning(issue: problem) }
            else if let match = preview.duplicate {
                InfoTag(match, symbol: "square.on.square", color: .amber, dense: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 15)
    }
}
