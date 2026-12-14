import SwiftUI
import DaymarkCore

struct MemoryBriefingView: View {
    let result: MemoryBriefing
    let inspect: (MemoryFact) -> Void
    private var receipt: MemoryReceipt { result.receipt }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(receipt.session ? "Session briefing" : "Search results").font(.headline)
                    Spacer()
                    Text(receipt.date, format: .dateTime.month().day().hour().minute())
                        .foregroundStyle(.mutedInk).font(.callout)
                }
                TagFlow {
                    InfoTag(result.facts.count == 1 ? "1 claim" : "\(result.facts.count) claims", symbol: "link", color: .tide)
                    InfoTag(receipt.model ?? "Text and links", symbol: receipt.model == nil ? "text.magnifyingglass" : "brain", color: .memoryInk)
                    if receipt.numberedCitations == true {
                        InfoTag("Numbered citations", symbol: "list.number", color: .iris)
                    }
                    if let fallback = receipt.fallback { InfoTag(fallback, color: .amber) }
                }
                if receipt.numberedCitations == true {
                    DisclosureGroup("How to use these numbers") {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Each number belongs to this receipt. Choose the matching claim to open its evidence. Unavailable claims leave gaps in the numbering.")
                                .fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: receipt.id.uuidString)
                                .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                .accessibilityLabel("Receipt \(receipt.id.uuidString)")
                        }.font(.callout).foregroundStyle(.mutedInk)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                    }
                }
                if let run = receipt.run { MemoryMeasurement("Agent run", run.uuidString).textSelection(.enabled) }
                MemoryMeasurement("Estimated tokens", "\(receipt.estimatedTokens.formatted()) of \(receipt.budget.formatted())")
                if let bytes = receipt.contextByteLimit {
                    MemoryMeasurement("Context byte limit", bytes.formatted())
                }
                if let metrics = receipt.reuse {
                    MemoryMeasurement("Estimated tokens in new text", metrics.incrementalTokens.formatted())
                    MemoryMeasurement("Reused lines", metrics.reused.formatted())
                    MemoryMeasurement("Previous lines left out", metrics.dropped.formatted())
                }
                MemoryMeasurement("Retrieval time", receipt.milliseconds.formatted(.number.precision(.fractionLength(1))) + " ms")
                if result.changed {
                    MemoryNotice("Only unchanged claims appear here. Check Changes before reusing this briefing.")
                }
                if !result.context.isEmpty {
                    DisclosureGroup(result.changed ? "Remaining context" : "Exact context") {
                        Text(verbatim: result.context).font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                    }.foregroundStyle(.mutedInk)
                }
            }.panel()
            if result.facts.isEmpty && !result.changed {
                EmptyPanel("No matching claims", symbol: "magnifyingglass",
                           message: receipt.contextByteLimit == nil ?
                            "Try a different project, a shorter phrase or a larger token budget." :
                            "Try a larger byte limit, a different project or a shorter search phrase.")
                    .frame(minHeight: 150)
            }
            ForEach(result.facts) { fact in
                VStack(alignment: .leading, spacing: 10) {
                    if let number = receipt.selections.first(where: { $0.id == fact.id })?.citation {
                        Button("Citation #\(number)", systemImage: "doc.text.magnifyingglass") { inspect(fact) }
                            .buttonStyle(.link).font(.callout.weight(.medium)).monospacedDigit()
                            .accessibilityLabel("Open evidence for citation \(number)")
                    }
                    MemoryClaimRow(fact: fact) { inspect(fact) }
                    if let citation = fact.evidence.first {
                        Text(verbatim: citation.previewText).font(.callout).lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(.mutedInk)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) { Capsule().fill(fact.category.color.opacity(0.45)).frame(width: 2) }
                    }
                    if let selection = receipt.selections.first(where: { $0.id == fact.id }) {
                        MemoryReasons(selection: selection)
                    }
                }.panel()
            }
        }
    }
}

private struct MemoryReasons: View {
    let selection: MemorySelection
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TagFlow {
                ForEach(selection.reasons, id: \.self) { reason in
                    InfoTag(reason, color: reason == "Conflicting evidence" ? .coral : .memoryInk, dense: true)
                }
            }
            DisclosureGroup("Why this result?", isExpanded: $expanded) {
                VStack(spacing: 8) {
                    MemoryMeasurement("Keyword score", decimal(selection.signals.lexical))
                    MemoryMeasurement("Semantic score", decimal(selection.signals.semantic))
                    MemoryMeasurement("Graph score", decimal(selection.signals.graph))
                    MemoryMeasurement("Overlap with earlier results", selection.overlap.formatted(.percent.precision(.fractionLength(0))))
                    MemoryMeasurement("Combined score", decimal(selection.score))
                    Text("Scores help order these results. They do not measure whether a claim is true.")
                        .font(.caption).foregroundStyle(.mutedInk)
                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                }.padding(.top, 7)
            }.font(.callout)
        }
    }
    private func decimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(3)))
    }
}
