import DaymarkCore
import SwiftUI

struct TransformTaskRequest: Identifiable {
    let id = UUID()
    let rows: [TransformResult.Row]
    let total: Int
    let safe: [TransformResult.Row]
    init(rows: [TransformResult.Row], total: Int) {
        self.rows = rows
        self.total = total
        safe = rows.filter { $0.caution == nil && $0.value != nil }
    }

    func titles(page: Int, prefix: String) -> [Int: String] {
        guard prefix.utf8.count <= 512 else { return [:] }
        let lead = prefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = safe.dropFirst(page * 200).prefix(200)
        return Dictionary(uniqueKeysWithValues: items.compactMap { row in
            guard let value = row.value else { return nil }
            return (row.record, lead.isEmpty ? value : lead + " " + value)
        })
    }
}

/// Route a reviewed subset to ordinary, unplanned tasks. Use BatchCapture’s
/// duplicate and version checks without interpreting dates or Markdown.
struct TransformTasks: View {
    let request: TransformTaskRequest
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var prefix = ""
    @State private var projectID: UUID?
    @State private var plan: BatchPlan?
    @State private var selected = Set<Int>()
    @State private var page = 0
    @State private var busy = false
    @State private var problem: String?

    private var allowed: Bool {
        model.enabled(.transforms) && model.enabled(.tasks) && (projectID == nil || model.enabled(.projects))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(plan == nil ? "Create tasks from results" : "Review tasks").font(.title3.weight(.semibold))
                Spacer()
                if let plan {
                    InfoTag("\(selected.count) of \(plan.rows.count) selected", symbol: "checklist", color: .brand)
                } else {
                    InfoTag("\(request.rows.count) of \(request.total) records", symbol: "tablecells", color: .tide)
                }
            }
            if let plan { preview(plan) } else { setup }
            if let problem {
                HStack {
                    Text(problem).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 2)
                    if self.plan != nil { Button("Refresh") { prepare() }.fixedSize() }
                }
            }
            HStack {
                if plan != nil {
                    Button("Back") { plan = nil; selected.removeAll(); problem = nil }
                }
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let plan {
                    Button(selected.count == 1 ? "Add 1 task" : "Add \(selected.count) tasks") { add(plan) }
                        .buttonStyle(TransformAction())
                        .disabled(!allowed || selected.isEmpty || problem != nil)
                } else {
                    Button("Preview") { prepare() }.keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(TransformAction()).disabled(!allowed || request.safe.isEmpty)
                }
            }
        }.disabled(busy).interactiveDismissDisabled(busy).padding(20)
            .frame(width: 538, height: 495).foregroundStyle(.ink).background(.canvas).tint(.brand)
            .onChange(of: model.prefs.disabled) { _, _ in if !allowed && !busy { dismiss() } }
    }

    private var setup: some View {
        let rows = request.safe
        let skipped = request.rows.count - rows.count
        let titles = request.titles(page: page, prefix: prefix)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Each result becomes an unplanned task. Dates and project markers inside a title stay literal.")
                .foregroundStyle(.mutedInk).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("Start each title with")
                    TextField("Optional, e.g. Print badge for", text: $prefix)
                        .textFieldStyle(.roundedBorder).onChange(of: prefix) { problem = nil }
                }
                if model.enabled(.projects) {
                    let active = model.projects.filter { !$0.archived }
                    let names = Dictionary(grouping: active, by: { $0.name.lowercased() })
                    Picker("Assign to", selection: $projectID) {
                        Text("No project").tag(nil as UUID?)
                        if let projectID, !active.contains(where: { $0.id == projectID }) {
                            Text("Unavailable").tag(Optional(projectID))
                        }
                        ForEach(active) { project in
                            let repeated = names[project.name.lowercased(), default: []].count > 1
                            let suffix = repeated ? " (\(project.id.uuidString.prefix(6)))" : ""
                            Text(verbatim: project.name + suffix).lineLimit(1).tag(Optional(project.id))
                        }
                    }.onChange(of: projectID) { problem = nil }
                }
            }.panel(padding: 12)
            if skipped > 0 {
                Label(skipped == 1 ? "1 highlighted record left out" : "\(skipped) highlighted records left out",
                      systemImage: "exclamationmark.circle").foregroundStyle(.amber).font(.callout)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(titles.count == 1 ? "1 potential title" : "\(titles.count) potential titles").font(.headline)
                    Spacer()
                    if rows.count > 200 {
                        Text("Group").font(.callout).foregroundStyle(.mutedInk)
                        TransformPager(page: $page, count: rows.count, size: 200)
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 7) {
                        ForEach(titles.keys.sorted(), id: \.self) { record in
                            HStack {
                                Text(verbatim: "\(record)").monospacedDigit().foregroundStyle(.mutedInk).frame(width: 40, alignment: .leading)
                                Text(verbatim: titles[record] ?? "").lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel(padding: 12)
            Text("Only checked titles and the chosen project enter Tasks. Tools with task access can read them.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func preview(_ plan: BatchPlan) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                InfoTag(plan.rows.first?.projectName ?? "No project", symbol: "folder", color: .tide)
                Spacer()
                Button("Select new") { selected = Set(plan.rows.filter(\.selected).map(\.line)) }.controlSize(.small)
                Button("Clear") { selected.removeAll() }.controlSize(.small)
            }
            Text("Matching tasks and repeated titles start unchecked. Adding one creates a separate task.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(plan.rows) { row in
                        Toggle(isOn: Binding(get: { selected.contains(row.line) }, set: { checked in
                            if checked { selected.insert(row.line) } else { selected.remove(row.line) }
                        })) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(verbatim: "\(row.line)").monospacedDigit().foregroundStyle(.mutedInk).frame(width: 39, alignment: .leading)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(verbatim: row.title).fixedSize(horizontal: false, vertical: true)
                                    if let issue = row.problem { InfoTag(issue, color: .coral, dense: true) }
                                    else if let duplicate = row.duplicate {
                                        InfoTag(duplicate.replacingOccurrences(of: "line ", with: "record "), color: .amber, dense: true)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }.toggleStyle(.checkbox).disabled(row.problem != nil)
                        if row.line != plan.rows.last?.line { Divider() }
                    }
                }.padding(.trailing, 5)
            }.panel(padding: 13)
        }
    }

    private func prepare() {
        guard allowed, !busy else { return }
        guard prefix.utf8.count <= 512 else {
            problem = "Keep the optional action to 512 bytes or fewer."
            return
        }
        busy = true
        let values = request.titles(page: page, prefix: prefix), project = projectID
        let service = BatchCapture(database: model.db)
        let earlier = plan
        Task {
            defer { busy = false }
            do {
                let next = try await Task.detached(priority: .userInitiated) {
                    try service.previewTitles(values, projectID: project)
                }.value
                guard allowed else { dismiss(); return }
                selected = earlier.map { next.preservingSelection(selected, from: $0) } ??
                    Set(next.rows.filter(\.selected).map(\.line))
                plan = next
                problem = nil
            } catch { problem = error.localizedDescription }
        }
    }

    private func add(_ value: BatchPlan) {
        guard !busy, allowed, !selected.isEmpty, problem == nil else { return }
        busy = true
        let service = BatchCapture(database: model.db)
        let ids = selected
        Task {
            defer { busy = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) { try service.apply(value, lines: ids) }.value
                model.reload()
                dismiss()
                let count = result.tasks.count
                model.toast(count == 1 ? "Added 1 task" : "Added \(count) tasks") { [weak model] in
                    model?.write { db in try Triage(database: db).undo(result) }
                }
            } catch { problem = error.localizedDescription }
        }
    }
}
