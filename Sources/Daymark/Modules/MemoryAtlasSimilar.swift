import SwiftUI
import DaymarkCore

struct AtlasSimilar: View {
    let snapshot: MemoryAtlasSnapshot
    let center: MemoryFact
    @Binding var selection: String?
    let width: CGFloat
    let action: (AtlasAction) -> Void

    @State private var lastRank: String?

    private var neighbors: [MemoryNeighbor] { snapshot.matches }
    private var size: Int { width < 485 ? 4 : 6 }

    var body: some View {
        let chosen = neighbors.first { $0.id == selection } ?? (selection == center.id ? nil : neighbors.first)
        let item = chosen?.fact ?? center
        let onPage = item.id == center.id ? lastRank : item.id
        let index = neighbors.firstIndex { $0.id == onPage } ?? 0
        let start = index / size * size
        let page = Array(neighbors.dropFirst(start).prefix(size))
        HStack(spacing: 8) {
            Button { action(.choose(center)) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "scope")
                    Text(verbatim: center.atlasStatement).lineLimit(1)
                }.foregroundStyle(.iris).fontWeight(.medium).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Starting point\n" + center.atlasStatement)
            Spacer(minLength: 0)
            Button("Choose link") { action(.broader) }.buttonStyle(.link).fixedSize()
                .help("Open Links, choose a relationship, then Compare by meaning")
        }
        if !neighbors.isEmpty {
            AtlasFeature(width: width, item: item, score: chosen?.match.semantic,
                         comparisonOrigin: item.id == center.id, action: action) {
                AtlasViewport(plot: AtlasPlot(center: center, matches: page, start: start, selected: item), action: action) {
                    Label("Cosine", systemImage: "circle.dotted").foregroundStyle(.iris).fontWeight(.medium)
                        .help("Best match between two indexed fields. Shared names can give a perfect score.")
                    if snapshot.request.otherEntities || neighbors.contains(where: sharesEntity) {
                        Button {
                            action(.otherEntities)
                        } label: {
                            HStack(spacing: 4) {
                                if snapshot.request.otherEntities { Image(systemName: "checkmark") }
                                Text("New entities")
                            }.font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                                .padding(.horizontal, 7).frame(height: 24)
                                .foregroundStyle(snapshot.request.otherEntities ? Color.paper : .iris)
                                .background(snapshot.request.otherEntities ? Color.iris : .iris.opacity(0.09),
                                            in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(snapshot.request.otherEntities ? .isSelected : [])
                        .help("Exclude relationships sharing either entity with the starting point")
                    }
                }
            }
            .onAppear { selection = item.id }
            .onChange(of: item.id, initial: true) { _, id in if id != center.id { lastRank = id } }
            AtlasRows(title: "Closest matches", records: neighbors.enumerated().map {
                AtlasRecord(item: $1.fact, rank: $0 + 1, score: $1.match.semantic)
            }, selected: item.id, anchor: onPage, width: width, pageSize: size, choose: { action(.choose($0.item)) }, action: action)
        } else {
            VStack(spacing: 13) {
                EmptyPanel("No comparisons here", symbol: "circle.dotted", message: snapshot.inspected > 0 ?
                           "Try another starting point or clear the filters to see more nearby passages." :
                           "Choose an indexed relationship, or add embeddings in Memory. Similarity needs at least two current relationships with vectors.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    Button("Refresh", systemImage: "arrow.clockwise") { action(.retry) }
                    Button("Evidence", systemImage: "doc.text.magnifyingglass") { action(.inspect(center)) }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 220).panel()
        }
    }

    private func sharesEntity(_ neighbor: MemoryNeighbor) -> Bool {
        let endpoints = [center.subject.id, center.object.id]
        return endpoints.contains(neighbor.fact.subject.id) || endpoints.contains(neighbor.fact.object.id)
    }
}
