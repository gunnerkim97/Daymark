import SwiftUI
import DaymarkCore

private extension MemoryReceiptCheck.Status {
    var title: String {
        switch self {
        case .current: "Unchanged"
        case .revised: "Revised"
        case .newConflict: "New conflict"
        case .clearedConflict: "Conflict cleared"
        case .replaced: "Replaced"
        case .unavailable: "Unavailable"
        }
    }

    var color: Color {
        switch self {
        case .current, .clearedConflict: .tide
        case .replaced, .revised: .memoryInk
        case .newConflict: .coral
        case .unavailable: .mutedInk
        }
    }
}

struct MemoryReceiptChanges: View {
    let check: MemoryReceiptCheck
    let inspect: (MemoryFact) -> Void

    private var updates: [MemoryReceiptCheck.Item] { check.items.filter { $0.status != .current } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 0) {
                metric("Unchanged", value: check.unchanged, color: .tide)
                Divider()
                metric("Updated", value: check.updated, color: .memoryInk)
                Divider()
                metric("Unavailable", value: check.unavailable, color: .mutedInk)
            }.fixedSize(horizontal: false, vertical: true).panel()

            if updates.isEmpty {
                Label(check.items.isEmpty ? "The briefing contained no claims." : "All cited claims still match.",
                      systemImage: check.items.isEmpty ? "text.magnifyingglass" : "checkmark.seal")
                    .font(.headline).foregroundStyle(.ink)
                Text("This checks earlier citations. Search again to find new material.")
                    .font(.callout).foregroundStyle(.mutedInk)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        Text("No.").frame(width: 28, alignment: .trailing)
                        Text("Current evidence")
                        Spacer()
                        Text("Change").padding(.trailing, 19)
                    }.font(.caption.weight(.medium)).foregroundStyle(.mutedInk).padding(.bottom, 5)
                    ForEach(updates) { item in
                        Divider()
                        if let fact = item.fact {
                            Button { inspect(fact) } label: { row(item) }
                                .buttonStyle(.plain)
                                .help(fact.statement)
                                .accessibilityLabel("Claim \(item.id). \(fact.statement). \(item.status.title)")
                        } else { row(item) }
                    }
                }.panel()
                if check.unavailable > 0 {
                    Text("Discard unavailable lines from the earlier briefing. Their text stays hidden.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                MemoryMeasurement("Update only", tokens(check.estimatedTokens))
                MemoryMeasurement("Original briefing", tokens(check.remaining.receipt.estimatedTokens))
                if check.omitted > 0 {
                    MemoryMeasurement("Outside this budget", check.omitted.formatted())
                    Text("Open a changed claim for the full evidence. The update fits within \(check.budget.rawValue.formatted()) estimated tokens.")
                        .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if !check.context.isEmpty {
                    Divider()
                    DisclosureGroup("Show update for an agent") {
                        Text(verbatim: check.context).font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                    }.font(.callout)
                }
            }.panel()
        }
    }

    private func metric(_ label: String, value: Int, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value.formatted()).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(color)
            Text(label).font(.callout).foregroundStyle(.mutedInk)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    private func tokens(_ value: Int) -> String {
        value == 1 ? "1 estimated token" : "\(value.formatted()) estimated tokens"
    }

    // Keep the changed value visible when a long subject would consume
    // both lines. The button's help and accessible label retain the full claim.
    private func headline(_ fact: MemoryFact) -> String {
        let name = fact.subject.name
        if name.utf8.count <= 36 { return fact.statement }
        let short = String(name.prefix(10)) + "…"
        let claim = "\(short) \(fact.predicate.label) \(fact.object.name)"
        return fact.negated ? "Negated claim “\(claim)”" : claim
    }

    private func detail(_ fact: MemoryFact) -> String {
        guard let title = fact.evidence.first?.title, !title.isEmpty,
              title != fact.subject.name else { return fact.category.title }
        return title
    }

    private func row(_ item: MemoryReceiptCheck.Item) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(item.id.formatted()).monospacedDigit().foregroundStyle(.mutedInk)
                .frame(width: 28, alignment: .trailing).accessibilityLabel("Claim \(item.id)")
            VStack(alignment: .leading, spacing: 3) {
                if let fact = item.fact {
                    Text(verbatim: headline(fact)).fontWeight(.medium).foregroundStyle(.ink)
                        .lineLimit(2).multilineTextAlignment(.leading)
                    if item.conflicting && item.status != .newConflict {
                        Label("Competing evidence", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.coral).font(.caption)
                    } else {
                        Text(verbatim: detail(fact))
                            .font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                    }
                } else {
                    Text("Stop using this line").font(.callout).foregroundStyle(.mutedInk)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            InfoTag(item.status.title, color: item.status.color, dense: true)
                .fixedSize().frame(width: 105, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                .opacity(item.fact == nil ? 0 : 1).accessibilityHidden(true)
        }.padding(.vertical, 9).frame(minHeight: 43).contentShape(Rectangle())
            .accessibilityElement(children: .combine)
    }
}
