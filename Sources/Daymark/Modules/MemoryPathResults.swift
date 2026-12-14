import SwiftUI
import DaymarkCore

struct MemoryPathResults: View {
    let index: MemoryPathIndex
    let start: UUID
    @Binding var end: UUID?
    let suggestions: Bool
    let open: (UUID) -> Void
    let compose: ([UUID]) -> Void
    @State private var state = StateValue.loading

    private enum StateValue {
        case loading
        case cluster(MemoryPathCluster, [LibraryConnection])
        case path(MemoryPathResult)
        case error(String)
    }

    private struct Query: Hashable {
        let start: UUID
        let end: UUID?
        let suggestions: Bool
    }

    var body: some View {
        let query = Query(start: start, end: end, suggestions: suggestions)
        Group {
            switch state {
            case .loading:
                ProgressView("Following links…").controlSize(.small)
            case .cluster(let cluster, let nearby):
                MemoryPathOverview(cluster: cluster, suggestions: nearby, showingSuggestions: suggestions,
                                   open: open, choose: { end = $0 })
            case .path(let result):
                if result.status == .found {
                    MemoryPathEvidence(result: result, open: open, compose: compose, back: { end = nil }).id(query)
                } else {
                    unavailable(result.status)
                }
            case .error(let message):
                VStack(spacing: 15) {
                    Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.mutedInk)
                    Button("Back to linked notes") { end = nil }
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: query) { await search(query) }
    }

    @ViewBuilder private func unavailable(_ status: MemoryPathResult.Status) -> some View {
        let title = status == .hopLimit ? "No path within 8 steps" :
                   status == .searchLimit ? "Search limit reached" : "No path between these notes"
        let hint = status == .searchLimit ? "This group is large. Pick a closer note to explore a smaller area." :
                   suggestions ? "Try choosing another destination or adding a link in the note editor." :
                   "Try including suggestions to check for shared tags or a shared task."
        VStack(spacing: 15) {
            EmptyPanel(title, symbol: "point.topleft.down.curvedto.point.bottomright.up", message: hint)
                .fixedSize(horizontal: false, vertical: true)
            Button("Back to linked notes", systemImage: "chevron.left") { end = nil }
        }
    }

    private func search(_ query: Query) async {
        state = .loading
        let worker = Task.detached(priority: .userInitiated) { [index] () throws -> StateValue in
            if let end = query.end {
                return .path(try index.route(from: query.start, to: end, includeSuggestions: query.suggestions))
            }
            let cluster = try index.cluster(around: query.start)
            let candidates = query.suggestions ? index.suggestions(around: query.start) : []
            return .cluster(cluster, candidates)
        }
        do {
            let value = try await withTaskCancellationHandler(operation: { try await worker.value },
                                                              onCancel: { worker.cancel() })
            if !Task.isCancelled { state = value }
        } catch {
            if !Task.isCancelled { state = .error(error.localizedDescription) }
        }
    }
}

private struct MemoryPathEvidence: View {
    @EnvironmentObject private var model: Workspace
    let result: MemoryPathResult
    let open: (UUID) -> Void
    let compose: ([UUID]) -> Void
    let back: () -> Void
    @State private var selected = Set<UUID>()

    private var canAsk: Bool { model.enabled(.agents) && model.enabled(.library) }
    private var atLimit: Bool { selected.count >= AgentService.noteLimit }
    private var selection: [UUID] { result.notes.map(\.id).filter(selected.contains) }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Button("Linked notes", systemImage: "chevron.left", action: back)
                    .buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
                let authored = result.edges.count - result.suggestionCount
                if authored > 0 {
                    InfoTag(authored == 1 ? "1 link" : "\(authored) links", symbol: "link", color: .tide)
                }
                if result.suggestionCount > 0 {
                    InfoTag(result.suggestionCount == 1 ? "1 suggestion" : "\(result.suggestionCount) suggestions",
                            symbol: "link.badge.plus", color: .amber)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(result.notes) { node in
                        if node.depth > 0 { connector(result.edges[node.depth - 1]) }
                        noteCard(node)
                    }
                }.padding(.vertical, 2).padding(.horizontal, 1)
            }
            if canAsk {
                HStack(spacing: 10) {
                    if selected.isEmpty {
                        if result.notes.count <= AgentService.noteLimit {
                            Button("Select path") { selected = Set(result.notes.map(\.id)) }
                        }
                        Text("Choose up to \(AgentService.noteLimit) notes for context")
                            .font(.system(size: 12)).foregroundStyle(.mutedInk)
                    } else {
                        Button("Clear") { selected.removeAll() }
                        Text("\(selected.count) of \(AgentService.noteLimit) selected")
                            .font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.mutedInk)
                    }
                    Spacer(minLength: 0)
                    Button("Ask an agent…", systemImage: "bubble.left") { compose(selection) }
                        .disabled(selected.isEmpty).buttonStyle(.borderedProminent)
                        .help("Review the selected notes and choose a model before sending.")
                }
            }
        }
    }

    private func noteCard(_ node: MemoryPathNode) -> some View {
        let picked = selected.contains(node.id)
        return HStack(alignment: .top, spacing: 10) {
            Text("\(node.depth + 1)").font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.tide).frame(width: 24, height: 24)
                .background(.tide.opacity(0.11), in: Circle())
                .accessibilityLabel("Note \(node.depth + 1)")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Button { open(node.id) } label: {
                        Text(node.title).font(.system(size: 14, weight: .semibold))
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain).help("Open in Library\n" + node.title)
                    Spacer(minLength: 0)
                    InfoTag(node.origin, color: .mutedInk, dense: true).frame(maxWidth: 100, alignment: .trailing)
                }
                Text(node.excerpt.isEmpty ? "This note has no body text." : node.excerpt)
                    .font(.system(size: 12.5)).foregroundStyle(.mutedInk)
                    .lineLimit(result.notes.count >= 3 ? 1 : 2)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).help(node.excerpt)
                if let host = LibraryDocuments.website(node.sourceURL)?.host {
                    Label(host, systemImage: "globe").font(.system(size: 12)).lineLimit(1).foregroundStyle(.tide)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if canAsk {
                Toggle("Use \(node.title) as context", isOn: Binding(get: { selected.contains(node.id) }, set: { enabled in
                    if enabled && !atLimit { selected.insert(node.id) } else { selected.remove(node.id) }
                })).labelsHidden().toggleStyle(.checkbox)
                    .disabled(atLimit && !picked).help(atLimit && !picked ? "Clear a selection first." : "Include in context")
                    .frame(width: 20, height: 24)
            }
            IconButton("Open in Library", "arrow.up.right") { open(node.id) }
                .accessibilityLabel("Open \(node.title) in Library")
        }.panel(padding: 11)
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(picked ? Color.brand : .clear).allowsHitTesting(false))
    }

    private func connector(_ edge: MemoryPathEdge) -> some View {
        let color: Color = edge.isSuggestion ? .amber : .tide
        return HStack(spacing: 11) {
            Canvas { context, size in
                var line = Path()
                line.move(to: CGPoint(x: 0.75, y: 0))
                line.addLine(to: CGPoint(x: 0.75, y: size.height))
                context.stroke(line, with: .color(color.opacity(0.7)),
                               style: StrokeStyle(lineWidth: 1.5, dash: edge.isSuggestion ? [4, 3] : []))
            }.frame(width: 2, height: 28)
            Label(edge.pathLabel, systemImage: edge.pathSymbol)
                .font(.system(size: 12, weight: .medium)).foregroundStyle(color).lineLimit(1)
                .help(edge.pathLabel)
            if edge.isSuggestion { InfoTag("Suggested", color: .amber, dense: true).fixedSize() }
        }.padding(.leading, 22).accessibilityElement(children: .combine)
    }
}

extension MemoryPathEdge {
    var pathLabel: String {
        switch kind {
        case .link: return "Links to"
        case .reference: return "Mentions in text"
        case .reciprocal: return "Linked both ways"
        case .backlink: return "Linked from"
        case .mentionedBy: return "Mentioned by"
        case .sharedTag, .sharedTask: return reason
        }
    }

    var horizontalSymbol: String {
        switch kind {
        case .link: return "arrow.right"
        case .backlink, .mentionedBy: return "arrow.left"
        case .reciprocal: return "arrow.left.arrow.right"
        default: return pathSymbol
        }
    }

    var pathSymbol: String {
        switch kind {
        case .link: return "arrow.down"
        case .reference: return "text.quote"
        case .backlink, .mentionedBy: return "arrow.up"
        case .reciprocal: return "arrow.up.arrow.down"
        case .sharedTask: return "checklist"
        case .sharedTag: return "number"
        }
    }
}
