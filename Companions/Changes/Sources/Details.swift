import SwiftUI

extension SnapshotFact {
    var trustLabel: String {
        switch trust {
        case "statement": "Source says"
        case "proposal": "Proposed"
        default: trust.capitalized
        }
    }
    var trustColor: Color {
        switch trust {
        case "confirmed", "statement": .ocean
        case "rejected": .red
        default: .ochre
        }
    }
}

struct Details: View {
    @ObservedObject var reader: Reader
    let comparison: Comparison
    let row: Change
    @State private var showAll = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 7) {
                    if !reader.trail.isEmpty {
                        Button("Back", systemImage: "chevron.left") { reader.back() }
                    }
                    Tag(row.state.rawValue, row.state.color)
                    if let fact = row.visible(reader.revealed) {
                        Tag(fact.category.capitalized, .secondary)
                        Tag(fact.trustLabel, fact.trustColor)
                    }
                    Spacer(minLength: 5)
                    if row.differences.count == 1, let first = row.differences.first {
                        Text(first).font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
                if let fact = row.visible(reader.revealed) {
                    headline(fact)
                    if comparison.scopesDiffer || (reader.files.later?.snapshot.scopes.count ?? 0) > 1 {
                        Text(fact.project.map { "Project " + $0.uuidString } ?? "No assigned project")
                            .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    if row.differences.count > 1 {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                ForEach(row.differences, id: \.self) { Tag($0, .secondary) }
                            }.fixedSize()
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading) {
                                ForEach(row.differences, id: \.self) { Tag($0, .secondary) }
                            }
                        }
                    }
                    if row.state == .absent {
                        notice("Only the earlier file includes this relationship. Its source may have changed, moved or become private.")
                    }
                    if let change = comparison.replacement(of: fact), let next = change.later, row.later != nil {
                        Button { reader.follow(change) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "arrow.triangle.branch").font(.title2)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Replaced by").font(.callout.weight(.semibold))
                                    Text(verbatim: next.sentence).font(.headline)
                                        .lineLimit(3).multilineTextAlignment(.leading)
                                }
                                Spacer()
                                Image(systemName: "arrow.right.circle")
                            }
                            .foregroundStyle(Color.ocean)
                            .padding(15).tile(Color.ocean.opacity(0.07))
                        }
                        .buttonStyle(.plain)
                    } else if fact.supersededBy != nil {
                        notice("This claim was replaced. No linked replacement is available in this view.")
                    }
                    if let item = row.later {
                        EvidenceGroup(fact: item, side: .later, comparing: reader.revealed ? row : nil)
                    }
                    if let older = row.earlier, row.state != .same {
                        if reader.revealed {
                            EvidenceGroup(fact: older, side: .earlier, comparing: row)
                        } else {
                            revealAction
                        }
                    }
                    if row.later != nil {
                        connections(comparison.related(to: fact))
                    }
                } else {
                    Image(systemName: "eye.slash").font(.title).foregroundStyle(.secondary)
                    Text("Earlier text is hidden").font(.title2.weight(.semibold))
                    notice("The later file does not include this relationship. A source may have been withdrawn or the project selection may have changed.")
                    revealAction
                }
            }
            .frame(maxWidth: 780, alignment: .leading)
            .padding(23)
            .frame(maxWidth: .infinity)
        }
    }

    var revealAction: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Earlier exports can include private material that has since been withdrawn.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Show earlier text for this comparison", systemImage: "eye") { reader.toggleEarlier() }
        }
    }

    func notice(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .foregroundStyle(Color.ochre)
            .fixedSize(horizontal: false, vertical: true)
    }

    func headline(_ fact: SnapshotFact) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if fact.negated { Tag("Denied claim", .ochre) }
            Text(verbatim: fact.subject.name).font(.system(size: 23, weight: .bold))
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Image(systemName: "arrow.turn.down.right")
                    .foregroundStyle(Color.ocean).accessibilityHidden(true)
                Text(verbatim: fact.verb).font(.system(size: 15)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: fact.object.name).font(.system(size: 17, weight: .semibold))
            }
            if let end = fact.validUntil {
                Text("Until \(end.formatted(date: .abbreviated, time: .shortened))")
                    .font(.callout).foregroundStyle(Color.ochre)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder func connections(_ rows: [Change]) -> some View {
        if !rows.isEmpty {
            Divider()
            HStack {
                Text("Connected in the later file").font(.headline)
                Spacer()
                Text(rows.count.formatted()).monospacedDigit().foregroundStyle(.secondary)
            }
            Text("These claims mention the same subject or object in the same project.")
                .font(.callout).foregroundStyle(.secondary)
            LazyVStack(spacing: 0) {
                ForEach(rows.prefix(showAll ? rows.count : 4)) { related in
                    if let fact = related.later {
                        Button { reader.follow(related) } label: {
                            HStack(spacing: 9) {
                                Image(systemName: related.state.symbol).foregroundStyle(related.state.color)
                                    .accessibilityLabel(related.state.rawValue)
                                Text(verbatim: fact.sentence)
                                    .multilineTextAlignment(.leading).lineLimit(2)
                                Spacer()
                                Image(systemName: "chevron.right").foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle()).padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        Divider()
                    }
                }
            }
            if rows.count > 4 {
                Button(showAll ? "Show fewer" : "Show all \(rows.count.formatted())") { showAll.toggle() }
            }
        }
    }
}

struct EvidenceGroup: View {
    let fact: SnapshotFact
    let side: Side
    let comparing: Change?
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("\(side.rawValue) evidence").font(.headline)
                Spacer()
                Text("\(fact.evidenceCount.formatted()) \(fact.evidenceCount == 1 ? "passage" : "passages")")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            if side == .earlier, comparing?.later != nil {
                Text(verbatim: fact.sentence).font(.body.weight(.medium)).textSelection(.enabled)
                Tag(fact.trustLabel, fact.trustColor)
            }
            ForEach(fact.evidence.indices, id: \.self) { i in
                let passage = fact.evidence[i]
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: passage.title).font(.body.weight(.semibold)).lineLimit(2)
                        Spacer()
                        Text(passage.recordedAt.formatted(date: .abbreviated, time: .omitted))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    let update = comparing.flatMap { PassageChange.compare(i, side: side, row: $0) }
                    if let update { Tag(update.label, side == .later ? .ocean : .ochre) }
                    quote(passage.quote, highlight: update?.highlight)
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 11)
                        .overlay(alignment: .leading) {
                            Capsule().fill(side == .earlier ? Color.ochre : Color.ocean).frame(width: 2.5)
                        }
                    HStack {
                        Text(verbatim: passage.location == "details" ? "Entry text" : passage.location)
                        Spacer()
                        Text(verbatim: passage.source.kind == "memoryEntry" ? "Memory entry" : passage.source.kind)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                    if expanded {
                        detail("Record", passage.source.id.uuidString)
                        detail("Source revision", passage.revision)
                        detail("Source trust", passage.trust)
                    }
                }
                .textSelection(.enabled)
            }
            if fact.evidenceCount > fact.evidence.count {
                Text("The export includes \(fact.evidence.count) of these passages.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            DisclosureGroup("Technical details", isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 7) {
                    if let project = fact.project { detail("Project", project.uuidString) }
                    detail("Claim", fact.id)
                    detail("Revision", fact.revision)
                    detail("Method", fact.method)
                    detail("Updated", fact.updated.ISO8601Format())
                    if let start = fact.validFrom { detail("From", start.ISO8601Format()) }
                    if let end = fact.validUntil { detail("Until", end.ISO8601Format()) }
                    if let counts = fact.origins {
                        detail("Firsthand", String(counts.firsthand))
                        detail("Traced", String(counts.traced))
                        detail("Unresolved", String(counts.unresolved))
                    }
                }
                .textSelection(.enabled).padding(.top, 7)
            }
            .font(.callout)
        }
        .padding(16).tile()
    }

    func quote(_ text: String, highlight: Range<String.Index>?) -> Text {
        guard let highlight else { return Text(verbatim: text) }
        let color = side == .later ? Color.ocean : Color.ochre
        var value = AttributedString(text)
        if let span = Range(highlight, in: value) {
            value[span].backgroundColor = color.opacity(0.13)
            value[span].foregroundColor = color
            value[span].inlinePresentationIntent = .stronglyEmphasized
        }
        return Text(value)
    }

    func detail(_ name: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(name).foregroundStyle(.secondary).frame(width: 95, alignment: .leading)
            Text(verbatim: value).font(.caption.monospaced()).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.caption)
    }
}
