import SwiftUI
import DaymarkCore

struct AtlasDetail: View {
    let item: MemoryFact
    var score: Double?
    var comparisonOrigin = false
    var stacked = false
    let action: (AtlasAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 5) {
                InfoTag(item.trust.label, symbol: item.trust.atlasSymbol, color: item.trust.atlasColor, dense: true)
                Spacer(minLength: 0)
                if let score { AtlasScore(score: score).font(.system(size: 13, weight: .semibold)) }
                else if let state = item.atlasState { InfoTag(state, color: .mutedInk, dense: true) }
                else {
                    Label(item.category.atlasName, systemImage: item.category.atlasSymbol)
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                entity(item.subject)
                HStack(spacing: 6) {
                    if item.negated {
                        InfoTag("Negated", symbol: "nosign", color: .coral, dense: true)
                    } else {
                        Image(systemName: "arrow.down").frame(width: 17)
                    }
                    Text(verbatim: item.predicate.label).lineLimit(2).help(item.predicate.label)
                }
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(item.negated ? Color.coral : .mutedInk)
                entity(item.object)
            }
            if let evidence = item.evidence.first {
                Divider()
                source(evidence)
            }
            if !stacked { Spacer(minLength: 0) }
            HStack(spacing: 10) {
                Button("Evidence", systemImage: "doc.text.magnifyingglass") { action(.inspect(item)) }
                    .buttonStyle(.borderedProminent).help("Inspect this relationship and its sources")
                Spacer(minLength: 0)
                if item.active(at: Date()), !comparisonOrigin {
                    IconButton("Compare by meaning", "circle.grid.cross") { action(.compare(item)) }
                }
                more
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func entity(_ entity: MemoryEntity) -> some View {
        if item.active(at: Date()) {
            Button { action(.isolate(entity)) } label: {
                entityTitle(entity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Focus on \(entity.name)")
            .accessibilityLabel("Focus on \(entity.name)")
        } else {
            entityTitle(entity).help(entity.name)
        }
    }

    private func entityTitle(_ entity: MemoryEntity) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: entity.kind.atlasSymbol).font(.system(size: 13, weight: .medium))
                .foregroundStyle(entity.kind.atlasColor).frame(width: 17)
            Text(verbatim: entity.name).truncationMode(.middle).font(.system(size: 15, weight: .semibold))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func source(_ evidence: MemoryEvidence) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Label(evidence.title, systemImage: "doc.text")
                    .lineLimit(1).font(.system(size: 12.5, weight: .medium)).help(evidence.title)
                Spacer(minLength: 0)
                if item.evidenceCount > 1 {
                    Text("\(item.evidenceCount) sources").fixedSize().monospacedDigit()
                        .font(.system(size: 11.5)).foregroundStyle(.mutedInk)
                }
            }
            HStack(spacing: 6) {
                let location = evidence.location
                Text(verbatim: location.prefix(1).uppercased() + location.dropFirst())
                    .lineLimit(1).help(location)
                Spacer(minLength: 0)
                if evidence.recordedAt > .distantPast {
                    Text(evidence.recordedAt, format: .dateTime.month(.abbreviated).day().year())
                        .monospacedDigit().fixedSize()
                }
            }.font(.system(size: 11.5)).foregroundStyle(.mutedInk)
            if let quote = readableQuote(evidence) {
                Text(verbatim: quote)
                    .font(.system(size: 13)).foregroundStyle(.mutedInk)
                    .lineSpacing(2).lineLimit(stacked ? 3 : 5).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }

    private func readableQuote(_ evidence: MemoryEvidence) -> String? {
        if let field = evidence.fieldSummary { return field }
        let value = evidence.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard UUID(uuidString: value) == nil, !value.isEmpty, value != item.subject.name,
              value != item.object.name, value != evidence.title else { return nil }
        return "“" + value + "”"
    }


    private var more: some View {
        Menu {
            if item.active(at: Date()) {
                Button("Focus on \(item.subject.name.prefix(50))", systemImage: item.subject.kind.atlasSymbol) {
                    action(.isolate(item.subject))
                }
                if item.subject.id != item.object.id {
                    Button("Focus on \(item.object.name.prefix(50))", systemImage: item.object.kind.atlasSymbol) {
                        action(.isolate(item.object))
                    }
                }
                Divider()
            }
            Button("History of \(item.subject.name.prefix(50))", systemImage: "clock.arrow.circlepath") {
                action(.timeline(item.subject, item))
            }
            if item.subject.id != item.object.id {
                Button("History of \(item.object.name.prefix(50))", systemImage: "clock.arrow.circlepath") {
                    action(.timeline(item.object, item))
                }
            }
        } label: {
            Label("Explore", systemImage: "scope").font(.system(size: 12.5, weight: .medium)).frame(height: 28)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .help("Isolate a neighborhood or see how an entity changed")
    }
}
