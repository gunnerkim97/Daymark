import SwiftUI
import DaymarkCore

/// The input stays local until a person accepts the preview. Preparation and
/// saving both read a full task snapshot, so neither belongs on the UI thread.
struct BatchCaptureSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var projectID: UUID?
    @State private var shortcuts = true
    @State private var plan: BatchPlan?
    @State private var selected = Set<Int>()
    @State private var busy = false
    @State private var issue: String?

    init(projectID: UUID?, text: String = "", review: BatchPlan? = nil) {
        _text = State(initialValue: text)
        _projectID = State(initialValue: projectID)
        _plan = State(initialValue: review)
        _selected = State(initialValue: Set(review?.rows.filter(\.selected).map(\.line) ?? []))
    }

    var body: some View {
        Group {
            if let plan {
                BatchReview(plan: plan, selected: $selected, issue: issue,
                            back: { self.plan = nil; issue = nil }, cancel: { dismiss() },
                            refresh: { prepare(refreshing: plan) }, update: { update($0, editing: $1) },
                            accept: { save(plan) })
            } else {
                BatchInput(text: $text, projectID: $projectID, shortcuts: $shortcuts,
                           issue: issue, cancel: { dismiss() }, review: { prepare() })
                    .onChange(of: text) { issue = nil }
                    .onChange(of: projectID) { issue = nil }
            }
        }
        .padding(22).frame(width: 590, height: 570).background(.canvas)
        .disabled(busy)
        .interactiveDismissDisabled(busy)
        .overlay {
            if busy {
                ProgressView().controlSize(.small).padding(12).background(.regularMaterial, in: Circle())
            }
        }
    }

    private func prepare(refreshing previous: BatchPlan? = nil) {
        guard !busy else { return }
        let service = BatchCapture(database: model.db)
        let input = text, project = projectID, parse = shortcuts
        busy = true
        Task { @MainActor in
            do {
                let next = try await Task.detached(priority: .userInitiated) {
                    if let previous { return try service.refresh(previous) }
                    return try service.preview(input, projectID: project, shortcuts: parse)
                }.value
                busy = false
                update(next)
            } catch {
                busy = false
                issue = error.localizedDescription
            }
        }
    }

    private func update(_ next: BatchPlan, editing line: Int? = nil) {
        if let previous = plan {
            selected = next.preservingSelection(selected, from: previous, editing: line)
        } else {
            selected = Set(next.rows.filter(\.selected).map(\.line))
        }
        plan = next
        issue = nil
    }

    private func save(_ plan: BatchPlan) {
        guard !busy, !selected.isEmpty, model.enabled(.tasks) else { return }
        let service = BatchCapture(database: model.db), lines = selected
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try service.apply(plan, lines: lines)
                }.value
                let count = result.tasks.count
                let workspace = model
                workspace.reload()
                dismiss()
                workspace.toast(count == 1 ? "Added 1 task" : "Added \(count) tasks") { [weak workspace] in
                    workspace?.write { db in try Triage(database: db).undo(result) }
                }
            } catch { issue = error.localizedDescription }
        }
    }
}

private struct BatchInput: View {
    @Binding var text: String
    @Binding var projectID: UUID?
    @Binding var shortcuts: Bool
    let issue: String?
    let cancel: () -> Void
    let review: () -> Void
    @FocusState private var focused: Bool
    private var empty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Add a list").font(.title2.weight(.semibold))
                Spacer()
                if empty {
                    Button("Try an example", systemImage: "text.badge.plus") {
                        text = """
                        - [ ] Plan the next issue tomorrow 10:00 45m #writing !!
                          - [x] Collect ideas
                          - [ ] Outline the story
                        - [ ] Send the brief 15m
                        - [x] Book a studio
                        - [ ] Send the brief 15m
                        """
                        focused = true
                    }
                    .buttonStyle(.plain).foregroundStyle(.brand)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                TextEditor(text: $text)
                    .font(.system(size: 15)).lineSpacing(5)
                    .scrollContentBackground(.hidden).focused($focused)
                    .accessibilityLabel("Task list")
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Paste a checklist or type one task per line.")
                                .font(.system(size: 15)).foregroundStyle(.mutedInk)
                                .padding(.horizontal, 5).padding(.top, 1).allowsHitTesting(false)
                        }
                    }
                Divider()
                Label("Indent a line to make it a checklist step.", systemImage: "arrow.turn.down.right")
                    .font(.callout).foregroundStyle(.mutedInk).padding(.horizontal, 4)
            }
            .panel(padding: 14)
            VStack(alignment: .leading, spacing: 12) {
                BatchProjectPicker(projectID: $projectID)
                Divider()
                HStack {
                    Label("Read shortcuts", systemImage: "wand.and.stars")
                    CaptureExamplesButton()
                    Spacer()
                    Toggle("Read shortcuts", isOn: $shortcuts).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                if shortcuts {
                    TagFlow {
                        InfoTag("tomorrow", symbol: "calendar", dense: true)
                        InfoTag("10:00", symbol: "clock", dense: true)
                        InfoTag("45m", symbol: "timer", color: .mutedInk, dense: true)
                        InfoTag("#writing", color: .tide, dense: true)
                        InfoTag("+Studio", color: .iris, dense: true)
                        InfoTag("!!", color: .amber, dense: true)
                    }
                } else {
                    Text("Keep dates, tags and project names in the title.")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
            }.panel(padding: 15)
            if let issue { BatchWarning(issue: issue) }
            HStack {
                Text("Checked tasks are skipped by default.").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Review list", action: review)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .help("Review list (⌘Return)").disabled(empty)
            }
        }
        .onAppear { focused = true }
    }
}

struct BatchProjectPicker: View {
    @EnvironmentObject private var model: Workspace
    @Binding var projectID: UUID?
    var body: some View {
        let active = model.projects.filter { !$0.archived }
        let byName = Dictionary(grouping: active, by: { $0.name.lowercased() })
        HStack {
            Label("Default project", systemImage: "folder")
            Spacer()
            Picker("Default project", selection: $projectID) {
                Text("No project").tag(nil as UUID?)
                if let id = projectID, !active.contains(where: { $0.id == id }) {
                    Text("Unavailable").tag(Optional(id))
                }
                ForEach(active) { project in
                    let peers = byName[project.name.lowercased()] ?? []
                    Text(label(project, peers: peers)).tag(Optional(project.id))
                }
            }
            .labelsHidden().frame(width: 220, alignment: .trailing)
            .help("A +project in a task title takes priority over this choice.")
        }
    }

    private func label(_ project: Project, peers: [Project]) -> String {
        guard peers.count > 1 else { return project.name }
        let details = project.details.trimmingCharacters(in: .whitespacesAndNewlines)
        if !details.isEmpty && !peers.contains(where: { $0.id != project.id && $0.details == project.details }) {
            return "\(project.name) (\(details.prefix(36)))"
        }
        if !peers.contains(where: { $0.id != project.id && $0.tint == project.tint }) {
            return "\(project.name) (\(project.tint))"
        }
        return "\(project.name) (\(project.id.uuidString.prefix(6)))"
    }
}

struct BatchWarning: View {
    let issue: String
    var body: some View {
        Label(issue, systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(.coral).lineLimit(2).help(issue)
    }
}


struct BatchShortcut: View {
    let key: String
    let label: String
    var body: some View {
        HStack(spacing: 5) {
            Text(key).font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 5).frame(height: 18)
                .background(.wash, in: RoundedRectangle(cornerRadius: 4))
            Text(label).font(.system(size: 12))
        }
        .foregroundStyle(.mutedInk).accessibilityElement(children: .combine)
    }
}
