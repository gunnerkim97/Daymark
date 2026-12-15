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
    @State private var session: PocketMeaningSession?
    @State private var comparison: Comparison?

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
        let repair: KeyboardLayoutRecovery.Suggestion?
    }
    private struct Request: Equatable {
        let sessionID: UUID
        let query: Query
    }
    private struct Comparison {
        let request: Request
        let report: PocketMeaningIndex.Report
    }

    var body: some View {
        let query = Query(graph: graph?.id, text: text.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind)
        let request = session.map { Request(sessionID: $0.id, query: query) }
        let report = comparison?.request == request ? comparison?.report : nil
        List {
            controls(query, report: report)
            if let answer, answer.query == query {
                if let repair = answer.repair {
                    Button {
                        if let replacement = repair.applying(to: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                            text = replacement
                        }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Search for \(repair.result)").fontWeight(.medium)
                                Text(repair.direction == .english ? "English keyboard layout" : "Korean keyboard layout")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "keyboard") }
                    }
                    .accessibilityIdentifier("search.repair")
                }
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
                if let report, !report.matches.isEmpty {
                    Section {
                        rows(report.matches)
                    } header: {
                        Label("Similar by meaning", systemImage: "text.magnifyingglass")
                    } footer: {
                        Text("These are suggestions based on short excerpts. Open a record to check it.")
                    }
                }
                if answer.results.direct.isEmpty && answer.results.linked.isEmpty && answer.repair == nil {
                    if query.text.isEmpty {
                        ContentUnavailableView("Nothing here yet", systemImage: "magnifyingglass",
                                               description: Text("Search tasks, notes and projects saved on this device."))
                    } else if session == nil || report?.matches.isEmpty == true {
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
            let worker = Task.detached(priority: .userInitiated) {
                let results = try graph.search(query.text, kind: query.kind)
                let repair = results.direct.isEmpty && results.linked.isEmpty && !query.text.isEmpty
                    ? try graph.keyboardRepair(query.text, kind: query.kind) : nil
                return Answer(query: query, results: results, repair: repair)
            }
            let result = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: { worker.cancel() }
            if let result, !Task.isCancelled { answer = result }
        }
        .task(id: answer?.query == query ? request : nil) {
            guard let graph, let session, let request, !query.text.isEmpty,
                  let answer, answer.query == query, comparison?.request != request else { return }
            do {
                try await Task.sleep(for: .milliseconds(280))
                let value = try await session.search(query.text, in: graph, kind: query.kind, excluding: answer.results)
                try Task.checkCancellation()
                comparison = Comparison(request: request, report: value)
            } catch {
                // Cancelling a previous query must never replace the current results.
                guard !Task.isCancelled else { return }
                comparison = Comparison(request: request, report: .init(status: .failed))
            }
        }
    }

    private func controls(_ query: Query, report: PocketMeaningIndex.Report?) -> some View {
        Section {
            Picker("Show", selection: $kind) {
                Text("All").tag(WorkReference.Kind?.none)
                Text("Tasks").tag(Optional(WorkReference.Kind.task))
                Text("Notes").tag(Optional(WorkReference.Kind.note))
                Text("Projects").tag(Optional(WorkReference.Kind.project))
            }
            .pickerStyle(.segmented).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            if showMap != nil {
                Toggle(isOn: Binding(get: { session != nil }, set: { enabled in
                    comparison = nil
                    session = enabled ? PocketMeaningSession() : nil
                })) {
                    Label("Meaning", systemImage: "text.magnifyingglass").font(.body.weight(.medium))
                }
                .accessibilityIdentifier("search.meaning")
                .accessibilityHint("Compare recent excerpts with an installed English or Korean model on this device.")
                .listRowBackground(Color.clear)
            }
        } footer: {
            if session != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let report {
                        Text(report.status.label).accessibilityIdentifier("search.meaning.status")
                        if case .ready = report.status, report.matches.isEmpty {
                            Text("No additional similar records found.")
                        }
                    } else if !query.text.isEmpty {
                        HStack { ProgressView().controlSize(.small); Text("Comparing on this device…") }
                    } else {
                        Text("Type in English or Korean. Only installed models are used.")
                    }
                    Text("Up to \(PocketMeaningIndex.recordLimit) recent records in this filter. \(PocketMeaningIndex.searchLimit) searches per session.")
                }.fixedSize(horizontal: false, vertical: true)
            }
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
