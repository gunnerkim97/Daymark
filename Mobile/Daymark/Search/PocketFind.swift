import SwiftUI

extension PocketConnections.Input {
    @MainActor init(_ store: PocketStore) {
        self.init(tasks: store.tasks, projects: store.projects, notes: store.notes)
    }
}

/// Reuse one graph across keystrokes. A replaced snapshot immediately
/// removes old matches while its replacement builds off the main actor.
struct PocketConnectionReader<Content: View>: View {
    @EnvironmentObject private var store: PocketStore
    @State private var snapshot: Snapshot?
    let content: (PocketConnections?) -> Content

    private struct Snapshot {
        let input: PocketConnections.Input
        let graph: PocketConnections
    }

    var body: some View {
        let input = PocketConnections.Input(store)
        content(snapshot?.input == input ? snapshot?.graph : nil)
            .task(id: input) {
                guard snapshot?.input != input else { return }
                let worker = Task.detached(priority: .userInitiated) { try PocketConnections(input) }
                let graph = await withTaskCancellationHandler {
                    try? await worker.value
                } onCancel: { worker.cancel() }
                if let graph, !Task.isCancelled { snapshot = Snapshot(input: input, graph: graph) }
            }
    }
}

extension WorkVertex {
    var tint: Color {
        switch kind {
        case .note: .orange
        case .project: .teal
        default: .accentColor
        }
    }

    var symbol: String {
        switch kind {
        case .project: "folder.fill"
        case .note: "doc.text.fill"
        default: detail == "Done" ? "checkmark.circle.fill" : "checklist"
        }
    }
}

struct PocketNodeTitle: View {
    let vertex: WorkVertex
    var reasons: [String] = []
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: vertex.symbol).font(.headline).foregroundStyle(vertex.tint)
                .frame(width: 38, height: 38).background(vertex.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(vertex.kind.label)
            VStack(alignment: .leading, spacing: 4) {
                Text(vertex.title).font(.body.weight(.medium)).lineLimit(2)
                if reasons.isEmpty {
                    let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                                               : AnyLayout(HStackLayout(spacing: 7))
                    layout {
                        Text(vertex.kind.label).font(.caption.weight(.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(vertex.tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityHidden(true)
                        if !vertex.detail.isEmpty {
                            Text(vertex.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                } else {
                    ForEach(reasons, id: \.self) { reason in
                        Text(reason).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4).multilineTextAlignment(.leading).contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct PocketRecordRoute {
    var editing: WorkItem?
    var destination: WorkVertex?

    @MainActor mutating func open(_ vertex: WorkVertex, in store: PocketStore) {
        let before = PocketConnections.Input(store)
        store.tick()
        guard before == PocketConnections.Input(store) else { return }
        switch vertex.kind {
        case .task:
            if let item = store.tasks.first(where: { $0.id == vertex.id.id }) { editing = item }
        case .note, .project:
            destination = vertex
        default: break
        }
    }
}

extension View {
    func pocketRecordRoute(_ route: Binding<PocketRecordRoute>) -> some View {
        sheet(item: route.editing) { PocketTaskEditor(task: $0, isNew: false) }
            .navigationDestination(item: route.destination) { vertex in
                if vertex.kind == .note {
                    PocketNoteDetail(id: vertex.id.id)
                } else if vertex.kind == .project {
                    PocketProjectDetail(id: vertex.id.id)
                }
            }
    }
}

struct PocketFind: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @State private var route = PocketRecordRoute()
    @State private var center: WorkReference?

    var body: some View {
        NavigationStack {
            PocketConnectionReader { graph in
                PocketSearchList(graph: graph, showMap: { center = $0.id }) { item in
                    route.open(item, in: store)
                }
            }
            .navigationTitle("Search").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(item: $center) { PocketMap(start: $0) }
            .pocketRecordRoute($route)
        }
    }
}

struct PocketSearchList: View {
    let graph: PocketConnections?
    var showMap: ((WorkVertex) -> Void)?
    let select: (WorkVertex) -> Void
    @State private var text = ""
    @State private var kind: WorkReference.Kind?
    @State private var answer: Answer?

    init(graph: PocketConnections?, showMap: ((WorkVertex) -> Void)? = nil, select: @escaping (WorkVertex) -> Void) {
        self.graph = graph
        self.showMap = showMap
        self.select = select
        #if DEBUG
        if showMap != nil, ProcessInfo.processInfo.environment["DAYMARK_MOBILE_PREVIEW"] == "1" {
            _text = State(initialValue: ProcessInfo.processInfo.environment["DAYMARK_MOBILE_QUERY"] ?? "")
        }
        #endif
    }

    private struct Query: Equatable {
        let graph: UUID?
        let text: String
        let kind: WorkReference.Kind?
    }
    private struct Answer {
        let query: Query
        let results: PocketConnections.Results
    }

    var body: some View {
        let query = Query(graph: graph?.id, text: text.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind)
        List {
            Picker("Show", selection: $kind) {
                Text("All").tag(WorkReference.Kind?.none)
                Text("Tasks").tag(Optional(WorkReference.Kind.task))
                Text("Notes").tag(Optional(WorkReference.Kind.note))
                Text("Projects").tag(Optional(WorkReference.Kind.project))
            }
            .pickerStyle(.segmented).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if let answer, answer.query == query {
                if !answer.results.direct.isEmpty {
                    Section(query.text.isEmpty ? "Recent" : "Matches") { rows(answer.results.direct) }
                }
                if !answer.results.linked.isEmpty {
                    Section {
                        rows(answer.results.linked)
                    } header: {
                        Label("Connected records", systemImage: "link")
                    } footer: {
                        Text("Each result links directly to a match through a saved relationship.")
                    }
                }
                if answer.results.direct.isEmpty && answer.results.linked.isEmpty {
                    if query.text.isEmpty {
                        ContentUnavailableView("Nothing here yet", systemImage: "magnifyingglass",
                                               description: Text("Search tasks, notes and projects saved on this device."))
                    } else {
                        ContentUnavailableView.search(text: query.text)
                    }
                }
            } else {
                ProgressView("Searching…").frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
        }
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Title, text or #tag")
        .autocorrectionDisabled().textInputAutocapitalization(.never)
        .task(id: query) {
            guard let graph, answer?.query != query else { return }
            if !query.text.isEmpty { try? await Task.sleep(for: .milliseconds(70)) }
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: .userInitiated) { try graph.search(query.text, kind: query.kind) }
            let result = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: { worker.cancel() }
            if let result, !Task.isCancelled { answer = Answer(query: query, results: result) }
        }
    }

    private func rows(_ matches: [PocketConnections.Match]) -> some View {
        ForEach(matches) { match in
            let item = match.vertex
            HStack(spacing: 6) {
                Button { select(item) } label: {
                    PocketNodeTitle(vertex: item, reasons: match.reason.map { [$0] } ?? [])
                }.buttonStyle(.plain)
                if let showMap, let count = graph?.adjacent[item.id]?.count, count > 0 {
                    Button { showMap(item) } label: {
                        Label("\(count)", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.subheadline.weight(.medium)).monospacedDigit().frame(minWidth: 44, minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Show connections for \(item.title)").accessibilityValue("\(count) linked records")
                }
            }
        }
    }
}
