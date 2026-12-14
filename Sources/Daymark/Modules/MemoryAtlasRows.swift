import SwiftUI
import DaymarkCore

struct AtlasRecord: Identifiable {
    let item: MemoryFact
    var rank: Int?
    var score: Double?
    var event: MemoryAtlasDay.Event?
    var id: String { event?.id ?? item.id }
}

/// Reserve quantity, status and action columns for the entire page. Narrow
/// rows wrap the assertion so the numeric column remains aligned.
struct AtlasRows: View {
    let title: String
    let records: [AtlasRecord]
    let selected: String
    var anchor: String?
    let width: CGFloat
    let pageSize: Int
    let choose: (AtlasRecord) -> Void
    let action: (AtlasAction) -> Void

    @FocusState private var focus: String?

    private var index: Int { records.firstIndex { $0.id == (anchor ?? selected) } ?? 0 }
    private var start: Int { index / pageSize * pageSize }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                AtlasPager(count: records.count, size: pageSize, start: start, items: "items") { i in
                    if records.indices.contains(i) { choose(records[i]) }
                }
            }.frame(minHeight: 28)
            if !records.isEmpty {
                VStack(spacing: 3) {
                    ForEach(records.dropFirst(start).prefix(pageSize)) { record in
                        AtlasRow(record: record, selected: record.id == selected,
                                 width: width, focus: $focus,
                                 choose: { choose(record) }, action: action) { direction in
                            guard let i = records.firstIndex(where: { $0.id == record.id }),
                                  records.indices.contains(i + direction) else { return }
                            let target = records[i + direction]
                            choose(target)
                            focus = target.id
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 2)
    }
}

private struct AtlasRow: View {
    let record: AtlasRecord
    let selected: Bool
    let width: CGFloat
    let focus: FocusState<String?>.Binding
    let choose: () -> Void
    let action: (AtlasAction) -> Void
    let move: (Int) -> Void
    @State private var hover = false
    private var item: MemoryFact { record.item }
    private var accent: Color { record.score == nil ? .brand : .iris }
    private var narrow: Bool { width < 710 }
    private var quantity: String {
        if let score = record.score { return "Cosine \(score.formatted(.number.precision(.fractionLength(3))))" }
        if let event = record.event { return event.kind.atlasLabel }
        return item.evidenceCount == 1 ? "One source" : "\(item.evidenceCount) sources"
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                choose()
                focus.wrappedValue = record.id
            } label: {
                HStack(spacing: 9) {
                    leading
                    assertion
                    if width >= 710 {
                        InfoTag(item.trust.label, symbol: item.trust.atlasSymbol, color: item.trust.atlasColor, dense: true)
                            .frame(width: 110, alignment: .leading)
                    } else {
                        Image(systemName: item.trust.atlasSymbol).foregroundStyle(item.trust.atlasColor)
                            .help(item.trust.label).frame(width: 19)
                    }
                    trailing
                }
                .padding(.vertical, narrow ? 9 : 7)
                .frame(minHeight: 38).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable().focused(focus, equals: record.id).focusEffectDisabled()
            .onKeyPress(keys: [.upArrow, .downArrow]) { input in
                move(input.key == .upArrow ? -1 : 1)
                return .handled
            }
            .onKeyPress(.return) {
                action(.inspect(item))
                return .handled
            }
            .accessibilityHint("Use the up and down arrows to move. Return opens evidence.")
            .accessibilityLabel("\(item.atlasStatement). \(item.trust.label). \(quantity).")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help("\(item.atlasStatement)\n\(item.trust.label)\n\(quantity)")
            IconButton("Inspect evidence for \(item.atlasStatement.prefix(64))", "arrow.up.right") { action(.inspect(item)) }
        }
        .padding(.leading, 10).padding(.trailing, 4)
        .background(selected ? accent.opacity(0.105) : (hover ? Color.wash : .paper),
                    in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            let active = focus.wrappedValue == record.id
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(active ? accent : (selected ? accent.opacity(0.26) : .line.opacity(0.8)),
                              lineWidth: active ? 1.5 : 0.8)
                .allowsHitTesting(false)
        }
        .onHover { hover = $0 }
        .contextMenu {
            Button("Inspect evidence", systemImage: "doc.text.magnifyingglass") { action(.inspect(item)) }
            Button("History of \(item.subject.name.prefix(48))", systemImage: "clock.arrow.circlepath") {
                action(.timeline(item.subject, item))
            }
            if item.active(at: Date()) {
                Button("Focus on \(item.subject.name.prefix(48))", systemImage: "scope") { action(.isolate(item.subject)) }
                Button("Compare by meaning", systemImage: "circle.grid.cross") { action(.compare(item)) }
            }
        }
    }

    @ViewBuilder
    private var leading: some View {
        if let rank = record.rank {
            Text("\(rank)").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.iris).frame(width: 23, height: 23).background(.iris.opacity(0.10), in: Circle())
        } else if let event = record.event {
            Image(systemName: event.kind.atlasSymbol).foregroundStyle(event.kind.atlasColor).frame(width: 21)
        } else {
            Image(systemName: item.subject.kind.atlasSymbol).foregroundStyle(item.subject.kind.atlasColor).frame(width: 21)
        }
    }

    @ViewBuilder
    private var assertion: some View {
        if narrow {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: item.subject.name).truncationMode(.middle).fontWeight(.medium).lineLimit(1)
                HStack(spacing: 5) {
                    if item.negated { Image(systemName: "nosign").imageScale(.small).foregroundStyle(.coral) }
                    Text(verbatim: item.predicate.label).font(.system(size: 12)).lineLimit(1)
                        .foregroundStyle(item.negated ? Color.coral : .mutedInk)
                    Text(verbatim: item.object.name).truncationMode(.middle).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
        } else {
            HStack(spacing: 12) {
                Text(verbatim: item.subject.name).truncationMode(.middle).fontWeight(.medium).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 5) {
                    Image(systemName: item.negated ? "nosign" : "arrow.right").imageScale(.small)
                    Text(verbatim: item.predicate.label)
                }.frame(width: min(177, width * 0.174), alignment: .leading)
                    .foregroundStyle(item.negated ? Color.coral : .mutedInk).font(.system(size: 12))
                Text(verbatim: item.object.name).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            }.lineLimit(1)
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let score = record.score {
            AtlasScore(score: score).font(.system(size: 13, weight: .medium)).frame(width: 54, alignment: .trailing)
        } else if let event = record.event {
            Text(event.kind.atlasLabel).font(.system(size: 12, weight: .medium))
                .foregroundStyle(event.kind.atlasColor).frame(width: 69, alignment: .trailing)
        } else {
            HStack(spacing: 4) {
                Image(systemName: "doc.text").imageScale(.small)
                Text("\(item.evidenceCount)").monospacedDigit().frame(minWidth: 16, alignment: .trailing)
            }.frame(width: width < 500 ? 44 : 56, alignment: .trailing).foregroundStyle(.mutedInk)
        }
    }
}
