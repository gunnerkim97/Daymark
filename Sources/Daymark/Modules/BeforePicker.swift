import DaymarkCore
import SwiftUI

/// A shared search surface for the check editor and the rule tester.
/// A query beginning with # asks for an exact normalized tag.
struct BeforePicker: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @Binding var query: String
    var restrict: BeforeRule?
    var offersCreation = true
    let choose: (WorkItem) -> Void

    private struct Search: Equatable {
        let text: String
        let projects: Bool
        let revision: Int
    }

    @FocusState private var focused: Bool
    @State private var found: (Search, [WorkItem])?
    @State private var submitted: Search?
    @State private var failure: Search?
    private var search: Search {
        Search(text: query.trimmingCharacters(in: .whitespacesAndNewlines),
               projects: model.enabled(.projects), revision: model.revision)
    }

    var body: some View {
        let key = search
        let rows = found?.0 == key ? found?.1 : nil
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 8) {
                TextField("Find a task, project or #tag", text: $query)
                    .focused($focused).textFieldStyle(.roundedBorder)
                    .onSubmit { useLatest() }
                if rows?.first != nil {
                    Button("Choose first") { useLatest() }
                        .keyboardShortcut(.defaultAction)
                        .help("Choose the first task in these results")
                }
            }
            if failure == key {
                Text("Tasks could not be loaded. Reopen this check.").foregroundStyle(.amber)
            } else if let rows {
                if rows.isEmpty {
                    noResults
                } else {
                    LazyVStack(spacing: 7) {
                        ForEach(rows) { task in row(task) }
                    }
                }
            } else {
                ProgressView().controlSize(.small).accessibilityLabel("Looking up tasks")
            }
        }
        .task(id: key) { await find(key) }
        .onAppear { focused = true }
    }

    private func useLatest() {
        let latest = search
        guard let (from, rows) = found, from == latest else { submitted = latest; return }
        submitted = nil
        if let first = rows.first { choose(first) }
    }

    @ViewBuilder private var noResults: some View {
        if restrict != nil {
            Text("Choose an open task in the original project. If the project is unavailable, create a new rule instead.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        } else if !query.isEmpty {
            Text("No matching open tasks. Use # for an exact tag or search by part of a name.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Button("Clear search") { query = ""; focused = true }
        } else {
            Text("No open tasks. Create a task first.").foregroundStyle(.mutedInk)
            if offersCreation {
                Button("Create task") { dismiss(); model.modal = .capture }
            }
        }
    }

    private func row(_ task: WorkItem) -> some View {
        Button { choose(task) } label: {
            HStack(spacing: 10) {
                Image(systemName: "checklist").foregroundStyle(.beforeInk)
                Text(verbatim: task.title).fontWeight(.medium)
                    .multilineTextAlignment(.leading).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(task.title)
                if let id = task.projectID, let project = model.item(Project.self, id: id) {
                    Text(verbatim: project.name).lineLimit(1).font(.callout)
                        .foregroundStyle(.mutedInk).frame(width: 120, alignment: .trailing)
                        .help(project.name)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
            }.contentShape(Rectangle()).panel(padding: 11)
        }.buttonStyle(.plain)
    }

    private func find(_ input: Search) async {
        failure = nil
        do {
            if !input.text.isEmpty { try await Task.sleep(for: .milliseconds(75)) }
            try await model.prepareSearchRecords(WorkItem.self, for: input.revision)
            if input.projects { try await model.prepareSearchRecords(Project.self, for: input.revision) }
            try Task.checkCancellation()
        } catch is CancellationError {
            return
        } catch {
            failure = input
            return
        }
        let projects = input.projects ? model.projects : []
        let candidates = model.tasks, restricted = restrict != nil, projectID = restrict?.projectID
        let result = await Task.detached(priority: .userInitiated) {
            let names = Dictionary(uniqueKeysWithValues: projects.filter { !$0.archived }.map { ($0.id, $0.name) })
            let tag = input.text.hasPrefix("#") ? BeforeCondition.normalize(input.text) : nil
            return candidates.filter { item in
                guard !item.isDone, item.projectID.map({ names[$0] != nil }) ?? true,
                      !restricted || item.projectID == projectID else { return false }
                if let tag { return BeforeCondition.tag(tag).matches(item) }
                return input.text.isEmpty || item.title.localizedStandardContains(input.text)
                    || item.projectID.map { names[$0]?.localizedStandardContains(input.text) == true } == true
                    || item.tags.contains { $0.localizedStandardContains(input.text) }
            }.sorted(by: WorkItem.plannedOrder)
        }.value
        guard !Task.isCancelled, input == search else { return }
        found = (input, result)
        if submitted == input, let first = result.first { choose(first) }
        submitted = nil
    }
}
