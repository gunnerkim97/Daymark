import SwiftUI
import DaymarkCore

struct MemoryRelatedEntities: View {
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.dismiss) private var dismiss
    let fact: MemoryFact
    let edit: (MemoryEntity) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            entity(fact.subject, "Subject")
            Divider()
            entity(fact.object, "Object")
        }.panel()
    }
    private func entity(_ item: MemoryEntity, _ title: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title).font(.caption).foregroundStyle(.mutedInk)
                    InfoTag(item.kind.rawValue.capitalized, color: .tide, dense: true)
                }
                Text(item.name).fontWeight(.medium).textSelection(.enabled).lineLimit(3)
                if !item.aliases.isEmpty {
                    TagFlow {
                        ForEach(item.aliases, id: \.self) { alias in InfoTag(alias, color: .mutedInk, dense: true) }
                    }
                }
            }
            Spacer()
            if item.kind != .value { Button("Names…") { edit(item) } }
            if item.kind != .value && fact.active(at: Date()) {
                IconButton("Find a path from this name", "point.topleft.down.to.point.bottomright.curvepath") {
                    desk.open(.trace)
                    desk.entity = item
                    dismiss()
                }
            }
            Button("Timeline") {
                desk.open(.timeline)
                desk.entity = item
                dismiss()
            }
        }
    }
}

struct MemoryEntityForm: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let fact: MemoryFact
    let entity: MemoryEntity
    @State private var splitting = false
    @State private var text = ""
    @State private var target: MemoryEntity?
    @State private var selected: MemorySourceKey?
    @State private var results: [MemoryEntity]?
    @State private var failure: String?
    @State private var busy = false
    @State private var proceed = false
    private var term: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { !term.isEmpty && (splitting ? selected != nil : target != nil) }

    var body: some View {
        MemorySheetFrame("Manage names", busy: busy, error: failure) {
            Text(entity.name).font(.title3.weight(.semibold)).lineLimit(3)
            Picker("Action", selection: $splitting) {
                Text("Merge names").tag(false)
                Text("Separate one source").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            if splitting {
                Text("Give this name a separate identity where it appears in the selected source. Other sources retain the current name.")
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Source", selection: $selected) {
                    Text("Select a source").tag(nil as MemorySourceKey?)
                    ForEach(fact.evidence) { row in
                        Text(row.title).tag(Optional(row.source))
                    }
                }
                TextField("New name", text: $text)
            } else {
                Text("Find another \(entity.kind.rawValue) by its exact name or alias. Choose which identity to keep.")
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Name to keep", text: $text)
                if let results {
                    if results.isEmpty { Text("No matching name in this scope.").foregroundStyle(.mutedInk) }
                    ForEach(results) { item in
                        Button {
                            target = item
                        } label: {
                            HStack {
                                Image(systemName: target == item ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(target == item ? Color.memoryInk : .mutedInk)
                                Text(item.name).fontWeight(.medium)
                                Spacer()
                                Text(String(item.id.suffix(9))).font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.mutedInk)
                            }.contentShape(Rectangle()).padding(10)
                                .background(.memoryInk.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain)
                    }
                }
            }
            Text(fact.project == nil ? "Only unassigned records are affected." : "Only records in this project are affected.")
                .font(.callout).foregroundStyle(.mutedInk)
        } actions: {
            Button("Cancel") { dismiss() }
            Spacer()
            Button(splitting ? "Separate…" : "Merge…") { proceed = true }.disabled(!valid)
                .buttonStyle(.borderedProminent)
        }
        .textFieldStyle(.roundedBorder)
        .onChange(of: splitting) { text = ""; failure = nil; results = nil; target = nil }
        .onChange(of: model.revision) { dismiss() }
        .task(id: text) {
            target = nil
            results = nil
            failure = nil
            guard !term.isEmpty && !splitting else { return }
            let name = term, project = fact.project, original = entity
            do {
                try await Task.sleep(for: .milliseconds(185))
                results = try await model.memoryJob { try $0.mergeTargets(for: original, named: name, project: project) }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
        .alert(splitting ? "Separate this source?" : "Merge these names?", isPresented: $proceed) {
            Button("Cancel", role: .cancel) {}
            Button("Apply") { apply() }
        } message: {
            Text("“\(entity.name)” will appear as “\(splitting ? term : target?.name ?? "")” for the selected scope. You can remove the rule in Entity rules.")
        }
    }

    private func apply() {
        guard valid else { return }
        busy = true
        let value = entity, row = fact, key = selected, keep = target, name = term, split = splitting
        Task {
            defer { busy = false }
            do {
                _ = try await model.memoryJob { service in
                    if split, let key {
                        try service.split(value, in: row, source: key, name: name)
                    } else if let keep {
                        try service.merge(value, into: keep, project: row.project)
                    } else { throw DaymarkError("Choose a name or source.") }
                }
                model.reload()
                dismiss()
                model.toast("Saved name rule")
            } catch { failure = error.localizedDescription }
        }
    }
}

struct MemoryAliasList: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    @State private var removal: MemoryAliasSummary?
    @State private var rules = [MemoryAliasSummary]()
    @State private var loading = true
    @State private var busy = false
    @State private var failure: String?
    private var request: String {
        "\(desk.project?.uuidString ?? "all")-\(model.revision)-\(shelf.revision)"
    }

    var body: some View {
        MemorySheetFrame("Entity rules", busy: busy, error: failure) {
            Text("Open a claim and choose Names to merge two identities or give one source a separate name. Removing a rule restores the original interpretation.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if loading {
                ProgressView().frame(maxWidth: .infinity, minHeight: 135)
            } else if rules.isEmpty && failure == nil {
                EmptyPanel("No name changes", symbol: "person.2", message: "Saved name rules for this scope will appear here.")
                    .frame(minHeight: 135)
            }
            ForEach(rules) { rule in
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        InfoTag(rule.split ? "Separate" : "Merge", color: .memoryInk, dense: true)
                        Text(rule.label ?? "Inactive name rule").fontWeight(.medium)
                        if rule.label == nil {
                            Text("An original name is no longer available in this scope.")
                                .font(.caption).foregroundStyle(.mutedInk)
                        }
                        Text(rule.created.formatted()).font(.caption).foregroundStyle(.mutedInk)
                    }
                    Spacer()
                    Button("Remove…") { removal = rule }
                }.panel()
            }
        }
        .task(id: request) {
            rules = []
            removal = nil
            failure = nil
            loading = true
            let project = desk.project
            do {
                rules = try await model.memoryJob { try $0.aliases(project: project) }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
            if !Task.isCancelled { loading = false }
        }
        .alert("Remove this name rule?", isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { value in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { remove(value) }
        } message: { value in
            if let label = value.label {
                Text("Daymark will reindex claims now grouped under “\(label)”.")
            } else {
                Text("This rule will no longer apply if its sources return.")
            }
        }
    }
    private func remove(_ rule: MemoryAliasSummary) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.memoryJob { try $0.removeAlias(rule) }
                model.reload()
            } catch { failure = error.localizedDescription }
        }
    }
}
