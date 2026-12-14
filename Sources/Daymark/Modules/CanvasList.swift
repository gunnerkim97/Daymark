import SwiftUI
import DaymarkCore

struct CanvasItemMenu: View {
    @EnvironmentObject private var model: Workspace
    let data: CanvasCardData
    let action: (CanvasAction) -> Void

    var body: some View {
        if !data.unavailable {
            Button(data.card.reference == nil ? "Edit sticky note…" : "Open \(data.kind.lowercased())",
                   systemImage: data.card.reference == nil ? "pencil" : "arrow.up.right") { action(.open(data.id)) }
        }
        if data.card.reference != nil, !data.unavailable, model.enabled(.workspaceMap) {
            Button("Show in Map", systemImage: ModuleID.workspaceMap.symbol) { action(.useMap(data.id)) }
        }
        Button("Move card…", systemImage: "arrow.up.and.down.and.arrow.left.and.right") { action(.edit(data.id)) }
        Button("Connect to…", systemImage: "arrow.right") { action(.startArrow(data.id)) }
        Divider()
        Button("Remove card…", systemImage: "trash", role: .destructive) { action(.remove(data.id)) }
    }
}

struct CanvasList: View {
    let cards: [CanvasCardData]
    let arrows: [CanvasBoard.Arrow]
    let edges: Bool
    let connecting: UUID?
    let action: (CanvasAction) -> Void
    @State private var search = ""

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let named = Dictionary(uniqueKeysWithValues: cards.map { ($0.id, $0) })
        let choices = cards.filter { item in
            query.isEmpty || item.title.localizedStandardContains(query) || item.kind.localizedStandardContains(query)
        }
        let filtered = arrows.filter { arrow in
            query.isEmpty || arrow.label.localizedStandardContains(query) ||
            named[arrow.from]?.title.localizedStandardContains(query) == true ||
            named[arrow.to]?.title.localizedStandardContains(query) == true
        }
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                TextField(edges ? "Find an arrow or card" : "Find a card", text: $search)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 244)
                Spacer(minLength: 6)
                if connecting != nil {
                    Text("Choose a card").font(.callout).foregroundStyle(.tide)
                    Button("Cancel") { action(.choose(nil)) }
                } else {
                    let count = edges ? filtered.count : choices.count
                    InfoTag(edges ? count == 1 ? "1 arrow" : "\(count) arrows" : count == 1 ? "1 card" : "\(count) cards",
                            color: edges ? .iris : .tide)
                }
            }
            if edges && arrows.isEmpty {
                EmptyPanel("No arrows yet", symbol: "arrow.right",
                           message: "Choose Connect on a card, then pick a second card. Your links appear here.")
            } else if edges ? filtered.isEmpty : choices.isEmpty {
                EmptyPanel("No matches", symbol: "magnifyingglass", message: "Try a different name.")
            } else {
                PageScroll {
                    LazyVStack(spacing: 9) {
                        if edges {
                            ForEach(filtered) { arrow in
                                if let a = named[arrow.from], let b = named[arrow.to] { link(arrow, from: a, to: b) }
                            }
                        } else {
                            ForEach(choices) { value in row(value) }
                        }
                    }.padding(.bottom, 12)
                }
            }
        }
    }

    private func row(_ data: CanvasCardData) -> some View {
        HStack(spacing: 10) {
            Button {
                if connecting != nil { action(.choose(data.id)) }
                else if data.unavailable { action(.locate(data.id)) }
                else { action(.open(data.id)) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: data.symbol).font(.system(size: 16)).foregroundStyle(data.color)
                        .frame(width: 38, height: 38).background(data.color.opacity(0.095), in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 7) {
                        Text(data.title).fontWeight(.semibold).lineLimit(2).help(data.title)
                        HStack(spacing: 6) {
                            InfoTag(data.kind, color: data.color, dense: true)
                            if let record = data.record { CanvasCardFacts(record: record, color: data.color) }
                        }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).multilineTextAlignment(.leading).disabled(data.id == connecting)
            if connecting == nil {
                IconButton("Locate on canvas", "scope") { action(.locate(data.id)) }
                if cards.count >= 2 {
                    IconButton("Connect to another card", "arrow.right") { action(.startArrow(data.id)) }
                }
                Menu { CanvasItemMenu(data: data, action: action) } label: { Image(systemName: "ellipsis") }
                    .fixedSize().menuIndicator(.hidden).accessibilityLabel("More actions for \(data.title)")
            } else if connecting == data.id {
                InfoTag("From", color: .tide)
            } else {
                Button("Connect") { action(.choose(data.id)) }
            }
        }.panel(padding: 14)
    }

    private func link(_ arrow: CanvasBoard.Arrow, from: CanvasCardData, to: CanvasCardData) -> some View {
        HStack(spacing: 10) {
            endpoint(from)
            VStack(spacing: 3) {
                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                if !arrow.label.isEmpty {
                    InfoTag(arrow.label, color: .iris, dense: true).help(arrow.label)
                }
            }.frame(maxWidth: 100)
            endpoint(to)
            IconButton("Edit arrow", "pencil") { action(.editArrow(arrow)) }
        }.panel(padding: 14)
    }

    private func endpoint(_ item: CanvasCardData) -> some View {
        Button { action(.locate(item.id)) } label: {
            VStack(alignment: .leading, spacing: 6) {
                InfoTag(item.kind, symbol: item.symbol, color: item.color, dense: true)
                Text(item.title).lineLimit(2).fontWeight(.medium)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).multilineTextAlignment(.leading).help("Locate \(item.title)")
    }
}
