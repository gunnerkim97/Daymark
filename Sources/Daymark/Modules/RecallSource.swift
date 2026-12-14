import SwiftUI
import DaymarkCore

struct RecallSource: View {
    @EnvironmentObject private var model: Workspace
    @Binding var scope: RecallScope
    @State private var showing = false
    let changed: () -> Void

    private var label: (String, String) {
        switch scope {
        case .library: return ("All notes", "books.vertical")
        case .note(let id): return (model.item(Note.self, id: id)?.title ?? "Missing note", "doc.text")
        case .task(let id): return (model.enabled(.tasks) ? model.item(WorkItem.self, id: id)?.title ?? "Missing task" : "Tasks off", "checklist")
        case .project(let id): return (model.enabled(.projects) && model.enabled(.tasks)
            ? model.item(Project.self, id: id)?.name ?? "Missing project" : "Unavailable", "folder")
        }
    }

    var body: some View {
        let value = label
        Button {
            showing = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: value.1).foregroundStyle(.tide)
                Text(value.0).lineLimit(1).truncationMode(.middle).font(.system(size: 12, weight: .medium))
                    .frame(minWidth: 75, maxWidth: 115, alignment: .leading)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.mutedInk)
            }.padding(.horizontal, 10).frame(height: 32)
                .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Search within \(value.0)")
            .accessibilityLabel("Search scope, \(value.0)")
            .popover(isPresented: $showing) {
                RecallSourceChoices(scope: scope) { newValue in
                    scope = newValue
                    showing = false
                    changed()
                }
            }
    }
}

private struct RecallSourceChoices: View {
    enum Category: String, CaseIterable { case note = "Notes", task = "Tasks", project = "Projects" }
    struct Row: Identifiable {
        let id: UUID
        let title: String
        let scope: RecallScope
        let detail: String
    }
    @EnvironmentObject private var model: Workspace
    let scope: RecallScope
    let choose: (RecallScope) -> Void
    @State private var category: Category
    @State private var query = ""
    @State private var current = 0
    @FocusState private var focused: Bool

    init(scope: RecallScope, choose: @escaping (RecallScope) -> Void) {
        self.scope = scope
        self.choose = choose
        switch scope {
        case .project: _category = State(initialValue: .project)
        case .task: _category = State(initialValue: .task)
        default: _category = State(initialValue: .note)
        }
    }

    private var categories: [Category] {
        var result: [Category] = [.note]
        if model.enabled(.tasks) {
            result.append(.task)
            if model.enabled(.projects) { result.append(.project) }
        }
        return result
    }

    private func matches() -> [Row] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func match(_ title: String) -> Bool { term.isEmpty || title.localizedCaseInsensitiveContains(term) }
        func short(_ id: UUID) -> String { String(id.uuidString.prefix(6)) }
        switch category {
        case .note:
            return model.items(Note.self).lazy.filter { match($0.title) }.prefix(80).map {
                Row(id: $0.id, title: $0.title, scope: .note($0.id), detail: short($0.id))
            }
        case .task:
            guard model.enabled(.tasks) else { return [] }
            let attached = Set(model.items(Note.self).flatMap(\.relatedTaskIDs))
            return model.tasks.lazy.filter { attached.contains($0.id) && match($0.title) }.prefix(80).map {
                Row(id: $0.id, title: $0.title, scope: .task($0.id), detail: short($0.id))
            }
        case .project:
            guard model.enabled(.tasks), model.enabled(.projects) else { return [] }
            let attached = Set(model.items(Note.self).flatMap(\.relatedTaskIDs))
            let ids = Set(model.tasks.lazy.filter { attached.contains($0.id) }.compactMap(\.projectID))
            return model.projects.lazy.filter { ids.contains($0.id) && match($0.name) }.prefix(80).map {
                Row(id: $0.id, title: $0.name, scope: .project($0.id), detail: short($0.id))
            }
        }
    }

    var body: some View {
        let rows = matches()
        VStack(alignment: .leading, spacing: 10) {
            Button("Search all notes", systemImage: "books.vertical") { choose(.library) }
                .buttonStyle(.plain).foregroundStyle(.brand)
            if categories.count > 1 {
                Picker("Scope", selection: $category) {
                    ForEach(categories, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented)
            }
            TextField("Find by name", text: $query).focused($focused)
                .onChange(of: category) { _, _ in query = ""; current = 0; focused = true }
                .onChange(of: query) { _, _ in current = 0 }
                .onKeyPress(.downArrow) { current = min(max(0, rows.count - 1), current + 1); return .handled }
                .onKeyPress(.upArrow) { current = max(0, current - 1); return .handled }
                .onSubmit {
                    let fresh = matches()
                    if fresh.indices.contains(current) { choose(fresh[current].scope) }
                }
            if rows.isEmpty {
                Text(category == .note ? "No notes found." : "No matches with attached notes.")
                    .foregroundStyle(.mutedInk).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(rows.enumerated()), id: \.element.id) { index, option in
                                Button { choose(option.scope) } label: {
                                    HStack {
                                        Text(option.title).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer()
                                        if option.scope == scope { Image(systemName: "checkmark").foregroundStyle(.brand) }
                                        Text(option.detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(.mutedInk)
                                    }.padding(7).background(current == index ? Color.brand.opacity(0.11) : .clear,
                                                              in: RoundedRectangle(cornerRadius: 7)).contentShape(Rectangle())
                                }.buttonStyle(.plain).id(index).help(option.title)
                            }
                        }
                    }.onChange(of: current) { _, value in proxy.scrollTo(value) }
                        .onChange(of: query) { _, _ in proxy.scrollTo(0, anchor: .top) }
                        .onChange(of: category) { _, _ in proxy.scrollTo(0, anchor: .top) }
                }
            }
        }.padding(14).frame(width: 320, height: 310)
            .onAppear {
                if !categories.contains(category) { category = .note }
                focused = true
            }
    }
}
