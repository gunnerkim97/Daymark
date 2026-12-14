import DaymarkCore
import SwiftUI

struct AtlasTopics: View {
    let map: MemoryTopicMap
    let preferred: String?
    @Binding var selection: String?
    @Binding var field: MemoryTopicField
    let width: CGFloat
    let action: (AtlasAction) -> Void
    @EnvironmentObject private var model: Workspace
    @State private var example: MemoryExamplePair?
    @State private var reference: String?
    @State private var differentSources = false
    @State private var page = 0
    @State private var help = false

    private var pageSize: Int { width >= 730 ? 6 : 4 }
    private var linked: Bool { width >= 755 }
    private var suggestions: [MemoryTopicMap.Neighbor] {
        guard let base else { return [] }
        return map.neighbors(of: base.id, differentSources: differentSources)
    }
    private var base: MemoryTopicMap.Point? {
        map.point(reference) ?? map.point(selection) ?? map.point(preferred) ?? map.points.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            options
            if help { instructions }
            if let base, map.points.count >= 2 {
                let rows = suggestions
                let match = rows.first { $0.id == selection }
                if linked {
                    HStack(alignment: .top, spacing: 17) {
                        plot(base, match: match, rows: rows)
                        Divider()
                        comparison(base, match: match).frame(width: min(316, width * 0.36), alignment: .leading)
                    }.panel()
                } else {
                    plot(base, match: match, rows: rows).panel(padding: 13)
                    comparison(base, match: match).panel()
                }
                ranking(rows, selected: match?.id)
            } else {
                unavailable
            }
        }.onAppear {
            reference = base?.id
            if let selected = base { selection = selected.id }
        }.onChange(of: pageSize) { page = 0 }
        .sheet(item: $example) { pair in
            MemoryExampleSheet(pair: pair).frame(width: 536, height: 485)
        }
    }

    private var options: some View {
        HStack(spacing: 8) {
            Picker("Compare using", selection: $field) {
                Text("Passages").tag(MemoryTopicField.passage)
                Text("Claims").tag(MemoryTopicField.statement)
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 192)
            Spacer(minLength: 3)
            if let label = map.model, width > 590 {
                Text(verbatim: label).font(.callout).lineLimit(1).help(label).foregroundStyle(.mutedInk)
            }
            if map.model != nil {
                InfoTag("\(map.points.count) of \(map.candidates) mapped", color: .iris, dense: true)
                    .help("Only items with a stored vector for this exact text are included.")
            }
            IconButton("How this map works", "questionmark.circle") { help.toggle() }
        }
    }

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Compare passages from the same model").font(.headline)
            Text("Choose Passages for the first cited quote, or Claims for the relationship wording. Daymark uses stored embeddings and never sends a request from this map.")
            Text("A is the starting point. Choose a dot or row to compare B. Numbers mark the closest matches. Click stacked points again to cycle through them. Arrow keys follow score order. Shift with an arrow pans the map.")
            Text("Two axes can lose detail. A smaller percentage means more of the original differences are hidden. Scores compare the full vectors. Matching language is no guarantee of agreement or independent evidence.")
        }.font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var unavailable: some View {
        VStack(alignment: .center, spacing: 12) {
            Image(systemName: "circle.grid.3x3").font(.system(size: 26)).foregroundStyle(.iris)
            Text(map.model == nil ? "Embeddings are off" : "Choose two or more indexed texts").font(.headline)
            Text(map.model == nil ? "To map related wording, choose an embedding model in Memory settings." :
                    "Only \(map.points.count) of these \(map.candidates) items have a stored embedding for this field. Try the other field, change the filters or check indexing.")
                .multilineTextAlignment(.center).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 370)
            Button("Memory settings") { model.go(.memory, section: .memorySettings) }
        }.frame(maxWidth: .infinity, minHeight: 215).panel()
    }

    private func plot(_ base: MemoryTopicMap.Point, match: MemoryTopicMap.Neighbor?,
                      rows: [MemoryTopicMap.Neighbor]) -> some View {
        TopicPlot(map: map, base: base, match: match?.point, candidates: rows) { id in
            if id == base.id { selection = base.id; page = 0 }
            else if let index = rows.firstIndex(where: { $0.id == id }) {
                selection = id
                page = index / pageSize
            }
        } inspect: { item in action(.inspect(item)) }
    }

    private func comparison(_ base: MemoryTopicMap.Point, match: MemoryTopicMap.Neighbor?) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            preview(base, marker: "A", color: .brand)
            Divider()
            if let match {
                preview(match.point, marker: "B", color: .tide)
                HStack(spacing: 8) {
                    Button("Use B as start", systemImage: "arrow.left.arrow.right") {
                        reference = match.id
                        selection = base.id
                        let rows = map.neighbors(of: match.id, differentSources: differentSources)
                        page = (rows.firstIndex { $0.id == base.id } ?? 0) / pageSize
                    }
                    Spacer(minLength: 2)
                    score(match.cosine)
                }
                Button("More like A, less like B", systemImage: "text.magnifyingglass") {
                    example = MemoryExamplePair(base.fact, match.point.fact, field: map.field, separate: differentSources)
                }.help("Search beyond this page in the selected project, or across permitted projects when none is selected.")
            } else {
                Label("Choose a second point", systemImage: "cursorarrow.click")
                    .font(.headline).foregroundStyle(.tide)
                Text("Select a point on the map or a row below to compare the wording and open its source.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if linked { Spacer(minLength: 0) }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func preview(_ point: MemoryTopicMap.Point, marker: String, color: Color) -> some View {
        let fact = point.fact
        let title = fact.evidence.first?.title ?? fact.subject.name
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(marker).font(.system(size: 13, weight: .bold)).foregroundStyle(color)
                    .frame(width: 23, height: 23).background(color.opacity(0.12), in: Circle())
                Text(verbatim: title).font(.headline).lineLimit(2).help(title)
                Spacer(minLength: 3)
                IconButton("Open evidence for \(marker)", "doc.text.magnifyingglass") { action(.inspect(fact)) }
            }
            Text(verbatim: map.field.excerpt(fact) ?? "").font(.system(size: 13))
                .lineSpacing(2).lineLimit(linked ? 4 : 3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            TagFlow {
                InfoTag(fact.trust.label, symbol: fact.trust.atlasSymbol, color: fact.trust.atlasColor, dense: true)
                if fact.negated { InfoTag("Negated", symbol: "nosign", color: .coral, dense: true) }
                Button("Explore links") { action(.isolate(fact.subject)) }.buttonStyle(.link).font(.callout)
            }
        }
    }

    private func score(_ value: Double) -> some View {
        Text(value, format: .number.precision(.fractionLength(3))).font(.system(size: 14, weight: .semibold))
            .monospacedDigit().foregroundStyle(.iris).frame(width: 62, alignment: .trailing)
            .help("Cosine of the two selected embeddings")
            .accessibilityLabel("Cosine similarity \(value.formatted(.number.precision(.fractionLength(3))))")
    }

    private func ranking(_ rows: [MemoryTopicMap.Neighbor], selected: String?) -> some View {
        let start = min(page * pageSize, max(0, rows.count - 1))
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text("Closest to A").font(.headline)
                Spacer(minLength: 0)
                AtlasPager(count: rows.count, size: pageSize, start: start, items: "matches") { page = $0 / pageSize }
            }
            HStack {
                Toggle("Different sources only", isOn: $differentSources).toggleStyle(.checkbox)
                    .onChange(of: differentSources) {
                        page = 0
                        if !suggestions.contains(where: { $0.id == selection }) { selection = reference }
                    }.help("Exclude shared sources and comparisons with incomplete citation lists. Copies may still agree.")
                Spacer(minLength: 0)
                Text("Cosine").frame(width: 62, alignment: .trailing)
                Color.clear.frame(width: 28, height: 1)
            }.font(.callout).foregroundStyle(.mutedInk)
            if rows.isEmpty {
                Text("No comparisons with separate citation lists. Show all sources to see every match.")
                    .foregroundStyle(.mutedInk).font(.callout)
            }
            ForEach(Array(rows.enumerated().dropFirst(start).prefix(pageSize)), id: \.element.id) { index, row in
                Divider()
                HStack(spacing: 8) {
                    Button {
                        selection = row.id
                    } label: {
                        HStack(spacing: 10) {
                            Text("\(index + 1)").font(.callout.weight(.semibold)).monospacedDigit()
                                .frame(width: 28, alignment: .trailing).foregroundStyle(selected == row.id ? Color.tide : .iris)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: row.point.fact.evidence.first?.title ?? row.point.fact.subject.name)
                                    .fontWeight(.medium).lineLimit(1)
                                Text(verbatim: map.field.excerpt(row.point.fact) ?? "").font(.callout).lineLimit(1)
                                    .foregroundStyle(.mutedInk)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if width >= 710 {
                                InfoTag(row.point.fact.trust.label, color: row.point.fact.trust.atlasColor, dense: true)
                                    .frame(width: 116, alignment: .trailing)
                            }
                            Text(selected == row.id ? "B" : "").fontWeight(.semibold).foregroundStyle(.tide)
                                .frame(width: 11).accessibilityHidden(true)
                            score(row.cosine)
                        }.padding(.vertical, 5)
                            .background(selected == row.id ? Color.tide.opacity(0.085) : .clear,
                                        in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected == row.id ? .isSelected : [])
                    IconButton("Open evidence for match \(index + 1)", "doc.text.magnifyingglass") {
                        action(.inspect(row.point.fact))
                    }
                }
            }
        }.panel()
    }
}
