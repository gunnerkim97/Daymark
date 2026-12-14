import SwiftUI
import DaymarkCore

struct MemoryExamplePair: Identifiable {
    let id = UUID()
    let first: String
    let second: String
    let firstVersion: String
    let secondVersion: String
    let field: MemoryTopicField
    let separate: Bool

    init(_ a: MemoryFact, _ b: MemoryFact, field: MemoryTopicField, separate: Bool) {
        first = a.id
        firstVersion = a.revision
        second = b.id
        secondVersion = b.revision
        self.field = field
        self.separate = separate
    }
}

struct MemoryExampleSheet: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    let pair: MemoryExamplePair
    #if DEBUG
    var observed: ((MemoryExamples.Emphasis, String?, Int, [String]) -> Void)?
    #endif
    @State private var swapped = false
    @State private var choice: MemoryExamples.Emphasis = .balanced
    @State private var separate: Bool
    @State private var comparison: MemoryExamples?
    @State private var loaded: Query?
    @State private var error: String?
    @State private var page = 0
    @State private var refresh = UUID()
    @State private var selected: MemoryFact?
    private let pageSize = 8

    init(pair: MemoryExamplePair) {
        self.pair = pair
        _separate = State(initialValue: pair.separate)
    }

    private struct Query: Equatable {
        let project: UUID?
        let pairID: UUID
        let swapped: Bool
        let revision: Int64
        let workspace: Int
        let refresh: UUID
    }

    private var query: Query {
        Query(project: desk.project, pairID: pair.id, swapped: swapped, revision: shelf.revision,
              workspace: model.revision, refresh: refresh)
    }

    private var current: MemoryExamples? {
        guard query == loaded, let comparison, comparison.transition.map({ Date() < $0 }) ?? true else { return nil }
        return comparison
    }

    var body: some View {
        MemorySheetFrame("Search by example", error: error) {
            if let current {
                examples(current)
                controls
                results(current)
                explanation(current)
            } else if error != nil {
                ContentUnavailableView("Choose two current examples", systemImage: "doc.text.magnifyingglass",
                                       description: Text("Return to Topics to pick two indexed passages or claims. Check that both sources are still available."))
                    .frame(maxWidth: .infinity, minHeight: 245)
            } else {
                ProgressView("Comparing saved vectors").frame(maxWidth: .infinity, minHeight: 150)
            }
        } actions: {
            if let current {
                let count = current.ranked(choice, differentSources: separate).count
                Button("Swap A and B", systemImage: "arrow.left.arrow.right") { swapped.toggle() }
                    .help("Search toward B and away from A")
                Spacer()
                if count > 0 {
                    Text("\(page * pageSize + 1)–\(min((page + 1) * pageSize, count)) of \(count)")
                        .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
                Button { page -= 1 } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous matches").help("Previous matches")
                    .keyboardShortcut(.leftArrow, modifiers: [.command]).disabled(page == 0)
                Button { page += 1 } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next matches").help("Next matches")
                    .keyboardShortcut(.rightArrow, modifiers: [.command]).disabled((page + 1) * pageSize >= count)
            } else {
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { refresh = UUID() }
            }
        }
        #if DEBUG
        .onChange(of: [choice.rawValue, current?.a.id ?? "", String(page), String(separate), error ?? ""], initial: true) {
            observed?(choice, current?.a.id, page, current?.ranked(choice, differentSources: separate).map(\.id) ?? [])
        }
        #endif
        .task(id: query) { await load(query) }
        .onChange(of: choice) { page = 0 }
        .onChange(of: separate) { page = 0 }
        .sheet(item: $selected) { fact in
            MemorySheet(panel: .fact(fact.id))
                .environmentObject(model).environmentObject(desk).environmentObject(shelf)
        }
    }

    @MainActor private func load(_ request: Query) async {
        comparison = nil
        selected = nil
        loaded = nil
        error = nil
        page = 0
        let examples = pair
        do {
            let result = try await model.memoryJob { service in
                try service.matchExamples(toward: request.swapped ? examples.second : examples.first,
                                          away: request.swapped ? examples.first : examples.second,
                                          project: request.project, field: examples.field)
            }
            guard !Task.isCancelled, query == request else { return }
            guard result.a.revision == (swapped ? examples.secondVersion : examples.firstVersion),
                  result.b.revision == (swapped ? examples.firstVersion : examples.secondVersion) else {
                throw DaymarkError("An example changed. Return to Topics and choose it again.")
            }
            loaded = request
            comparison = result
            if let next = result.transition {
                while next > Date() {
                    try await Task.sleep(for: .seconds(min(1800, max(0.05, next.timeIntervalSinceNow))))
                }
                if !Task.isCancelled, request == query { refresh = UUID() }
            }
        } catch {
            if !Task.isCancelled, query == request { self.error = error.localizedDescription }
        }
    }

    private func examples(_ result: MemoryExamples) -> some View {
        VStack(spacing: 9) {
            example(result.a, "A", color: .brand)
            Divider()
            example(result.b, "B", color: .tide)
        }.panel(padding: 12)
    }

    private func example(_ item: MemoryFact, _ marker: String, color: Color) -> some View {
        let text = pair.field.excerpt(item) ?? item.statement
        return HStack(spacing: 10) {
            Text(marker).font(.headline).frame(width: 23, height: 23).foregroundStyle(color)
                .background(color.opacity(0.12), in: Circle())
            Text(verbatim: text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading).help(text)
            IconButton("View evidence for \(marker)", "doc.text.magnifyingglass") { selected = item }
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Rank matches", selection: $choice) {
                Text("Nearest A").tag(MemoryExamples.Emphasis.nearest)
                Text("Favor A over B").tag(MemoryExamples.Emphasis.balanced)
                Text("Most distinct").tag(MemoryExamples.Emphasis.distinct)
            }.pickerStyle(.segmented).labelsHidden()
            Toggle("Exclude sources shared with A or B", isOn: $separate)
                .help("Check all recorded origins, even when only some citations are shown.")
        }
    }

    private func results(_ result: MemoryExamples) -> some View {
        let ranked = result.ranked(choice, differentSources: separate)
        return VStack(alignment: .leading, spacing: 10) {
            if ranked.isEmpty {
                Text(separate && !result.matches.isEmpty ? "All matches share a source with an example. Turn off the filter to review them." :
                        "No other current claim in this selection has a matching field and positive similarity to A.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    Text(pair.field == .passage ? "Passage" : "Claim").frame(maxWidth: .infinity, alignment: .leading)
                    Text("A").frame(width: 51, alignment: .trailing)
                    Text("B").frame(width: 51, alignment: .trailing)
                    Text("Score").frame(width: 55, alignment: .trailing)
                    Color.clear.frame(width: 13, height: 1)
                }.font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                ForEach(Array(ranked.dropFirst(page * pageSize).prefix(pageSize))) { item in
                    Divider()
                    row(item)
                }
            }
        }.panel(padding: 12)
    }

    private func row(_ item: MemoryExamples.Match) -> some View {
        let label = pair.field.excerpt(item.fact) ?? item.fact.statement
        return Button { selected = item.fact } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: label).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    TagFlow {
                        InfoTag(item.fact.trust.label, color: item.fact.trust.tint, dense: true)
                        if item.disputed { InfoTag("Disputed", color: .coral, dense: true) }
                        if item.fact.negated { InfoTag("Negated", color: .coral, dense: true) }
                        if !item.separate { InfoTag("Shared source", color: .iris, dense: true) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                value(item.toward, "A", .brand)
                value(item.away, "B", .tide)
                value(item.score(choice), "Score", .ink, width: 55).fontWeight(.semibold)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk).frame(width: 13)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open evidence for \(label)")
    }

    private func value(_ score: Double, _ label: String, _ color: Color, width: CGFloat = 51) -> some View {
        Text(score, format: .number.precision(.fractionLength(3)))
            .font(.callout).monospacedDigit().foregroundStyle(color).lineLimit(1)
            .frame(width: width, alignment: .trailing)
            .accessibilityLabel(Text("\(label) \(score, format: .number.precision(.fractionLength(3)))"))
    }

    private func explanation(_ result: MemoryExamples) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("How to read these scores").font(.headline)
            Text("A and B show similarity to each example from −1 to 1. Nearest uses A alone. Favor subtracts half of B. Most distinct subtracts all of B. A shared idea can still appear in a conflicting claim.")
            Text(desk.project == nil ? "Searching all permitted projects. Atlas page filters do not limit this search." :
                    "Searching this project only. Atlas page filters do not limit this search.")
            Text("Compared \(result.candidates) candidates from an approximate search using \(result.model). No connections were added.")
        }.foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
