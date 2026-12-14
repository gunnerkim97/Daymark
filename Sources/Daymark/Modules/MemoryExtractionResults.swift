import SwiftUI
import DaymarkCore

private extension MemoryClass {
    var extractionName: String {
        switch self {
        case .semantic: "Fact"
        case .episodic: "Event"
        case .procedural: "Process"
        case .preference: "Preference"
        case .decision: "Decision"
        case .negative: "Setback"
        case .prospective: "Next step"
        }
    }
}

struct MemoryExtractionResults: View {
    @ObservedObject var flow: MemoryExtractionFlow
    let review: MemoryExtraction.Review

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                if review.rows.isEmpty {
                    EmptyPanel("No suggestions to review", symbol: "text.magnifyingglass",
                               message: "A proposal needs two names in the same exact source quote. Try another passage or model.")
                        .frame(minHeight: 160)
                } else {
                    Text("Check each link against its source. Saved proposals include the cited passage in the local database and full backups.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    if review.rows.indices.contains(flow.position) {
                        MemoryExtractionCard(flow: flow, check: review.rows[flow.position])
                    }
                }
                if review.reply.discarded > 0 {
                    HStack {
                        Text("Invalid or repeated suggestions omitted")
                        Spacer()
                        Text(review.reply.discarded.formatted()).fontWeight(.medium).monospacedDigit()
                    }.font(.callout).foregroundStyle(.mutedInk)
                }
                if let tokens = review.reply.run.usage.totalTokens {
                    HStack {
                        Text("Reported tokens")
                        Spacer()
                        Text(tokens.formatted()).fontWeight(.medium).monospacedDigit()
                    }.font(.callout).foregroundStyle(.mutedInk)
                }
            }.padding(.horizontal, 18).padding(.vertical, 14)
        }.id(flow.position)
    }
}

private struct MemoryExtractionCard: View {
    @ObservedObject var flow: MemoryExtractionFlow
    let check: MemoryExtraction.Check
    private var item: MemoryExtraction.Suggestion { check.suggestion }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                InfoTag(item.category.extractionName, color: .tide)
                if !check.eligible {
                    InfoTag("Unavailable", color: .mutedInk)
                } else if check.competingSuggestions || !check.conflicts.isEmpty {
                    InfoTag("Possible conflict", symbol: "arrow.triangle.branch", color: .coral)
                }
                Spacer(minLength: 6)
                Button("Edit", systemImage: "pencil") { flow.edit(item) }.controlSize(.small)
            }
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                endpoint("Subject", item.subject, check.subjectMatch)
                GridRow(alignment: .firstTextBaseline) {
                    Text("Relationship").font(.callout).foregroundStyle(.mutedInk)
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right").font(.caption)
                        if item.negated { InfoTag("Negated", color: .coral, dense: true) }
                        Text(item.predicate.label)
                    }.foregroundStyle(.brand)
                }
                endpoint("Object", item.object, check.objectMatch)
            }
            MemoryExtractionQuote(item: item)
            if let issue = check.issue {
                warning(issue)
            } else if check.duplicate {
                warning("Already recorded, previously set aside or repeated from this source.")
            } else {
                if check.supports != nil {
                    Label("Adds another source to a pending proposal", systemImage: "link.badge.plus")
                        .font(.callout).foregroundStyle(.tide)
                }
                if check.competingSuggestions { warning("Another suggestion gives a different account.") }
                if !check.conflicts.isEmpty {
                    DisclosureGroup("Compare existing claims") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(check.conflicts) { fact in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(verbatim: fact.statement).fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    InfoTag(fact.trust.label, color: .mutedInk, dense: true)
                                }
                            }
                        }.padding(.top, 6)
                    }.font(.callout)
                }
                Toggle("Keep as a proposal", isOn: Binding(get: {
                    flow.kept.contains(item.id)
                }, set: { on in
                    if on { flow.kept.insert(item.id) } else { flow.kept.remove(item.id) }
                })).toggleStyle(.checkbox)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }

    private func endpoint(_ label: String, _ name: String, _ match: MemoryEntity?) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).font(.callout).foregroundStyle(.mutedInk)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                if let match {
                    Label(match.name == name ? "Existing entity" : "Links to \(match.name)", systemImage: "link")
                        .font(.caption).foregroundStyle(.tide).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").font(.callout)
            .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
    }
}

private struct MemoryExtractionQuote: View {
    let item: MemoryExtraction.Suggestion
    var body: some View {
        let proof = item.passage.evidence
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: proof.title).fontWeight(.medium).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading).help(proof.title)
                Text(verbatim: proof.location).monospacedDigit()
                    .multilineTextAlignment(.trailing).frame(maxWidth: 168, alignment: .trailing)
            }.font(.caption).foregroundStyle(.mutedInk)
            marked(proof.quote).lineSpacing(2).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }.padding(11).background(.wash, in: RoundedRectangle(cornerRadius: 10))
    }

    private func marked(_ value: String) -> Text {
        guard let range = MemoryExtraction.range(of: item.excerpt, in: value) else { return Text(verbatim: value) }
        var prefix = AttributedString(String(value[..<range.lowerBound]))
        var key = AttributedString(String(value[range]))
        var tail = AttributedString(String(value[range.upperBound...]))
        prefix.foregroundColor = .mutedInk
        tail.foregroundColor = .mutedInk
        key.foregroundColor = .ink
        key.backgroundColor = Color.tide.opacity(0.15)
        return Text(prefix + key + tail)
    }
}

struct MemoryExtractionEdit: View {
    @Binding var item: MemoryExtraction.Suggestion

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 13) {
                MemoryExtractionQuote(item: item)
                Grid(alignment: .leading, horizontalSpacing: 13, verticalSpacing: 10) {
                    GridRow {
                        Text("Subject").foregroundStyle(.mutedInk)
                        TextField("Subject", text: $item.subject)
                    }
                    GridRow {
                        Text("Relationship").foregroundStyle(.mutedInk)
                        HStack(spacing: 10) {
                            Picker("Relationship", selection: $item.predicate) {
                                ForEach(MemoryExtraction.Predicate.allCases, id: \.self) { predicate in
                                    Text(predicate.label).tag(predicate)
                                }
                            }.labelsHidden()
                            Toggle("Negated", isOn: $item.negated).toggleStyle(.checkbox)
                        }
                    }
                    GridRow {
                        Text("Object").foregroundStyle(.mutedInk)
                        TextField("Object", text: $item.object)
                    }
                    GridRow {
                        Text("Kind").foregroundStyle(.mutedInk)
                        HStack(spacing: 10) {
                            Picker("Kind", selection: $item.category) {
                                ForEach(MemoryClass.allCases, id: \.self) { category in
                                    Text(category.extractionName).tag(category)
                                }
                            }.labelsHidden()
                            Button("Swap names", systemImage: "arrow.up.arrow.down") {
                                let old = item.subject
                                item.subject = item.object
                                item.object = old
                            }
                        }
                    }
                }.textFieldStyle(.roundedBorder)
                if let issue = MemoryExtraction.issue(item) {
                    Label(issue, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.amber)
                } else {
                    Text("Use exact names from the quote. Checking your edits stays on this Mac.")
                        .font(.callout).foregroundStyle(.mutedInk)
                }
            }.padding(18)
        }
    }
}
