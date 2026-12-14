import SwiftUI
import DaymarkCore

private extension MemoryFollowReview.Difference {
    var label: String {
        switch self {
        case .initial: "Current"
        case .unchanged: "Unchanged"
        case .arrived: "New to results"
        case .revised: "Revised"
        case .newConflict: "New conflict"
        case .resolved: "Conflict cleared"
        }
    }
    var color: Color {
        switch self {
        case .initial: .memoryInk
        case .unchanged: .mutedInk
        case .arrived, .resolved: .tide
        case .revised: .iris
        case .newConflict: .coral
        }
    }
}

struct MemoryFollowChanges: View {
    @EnvironmentObject private var desk: MemoryDesk
    let review: MemoryFollowReview
    let busy: Bool
    let back: () -> Void
    let edit: () -> Void
    let accept: () -> Void
    @State private var filter: Filter = .all
    @State private var offset = 0
    private let size = 8
    private enum Filter { case all, changed, conflicts }

    private var visible: [MemoryFollowReview.Row] {
        review.rows.filter { row in
            switch filter {
            case .all: true
            case .changed: row.difference != .unchanged && row.difference != .initial
            case .conflicts: row.selection.conflicting
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Button("Questions", systemImage: "chevron.left", action: back).buttonStyle(.plain)
                Spacer()
                Button("Edit", systemImage: "pencil", action: edit)
                Button(review.previous == nil ? "Follow question" : "Use this comparison", action: accept)
                    .buttonStyle(.borderedProminent)
            }.disabled(busy)
            summary
            if !review.rows.isEmpty {
                HStack {
                    Picker("Show", selection: $filter) {
                        Text("All (\(review.rows.count))").tag(Filter.all)
                        if review.reset == nil { Text("Changed").tag(Filter.changed) }
                        Text("Conflicts (\(review.conflicts))").tag(Filter.conflicts)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Spacer(minLength: 0)
                    MemoryPager(offset: $offset, rows: max(0, visible.count - offset), page: size)
                }.onChange(of: filter) { offset = 0 }
                if visible.isEmpty {
                    Text(filter == .conflicts ? "No selected claims currently conflict." : "No new or revised claims.")
                        .foregroundStyle(.mutedInk)
                }
                ForEach(visible.dropFirst(offset).prefix(size)) { row in
                    detail(row)
                }
            } else {
                EmptyPanel("No matches now", symbol: "magnifyingglass",
                           message: "You can still follow the question and check again when you add more evidence.")
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(verbatim: review.question).font(.title3.weight(.semibold))
                .lineLimit(5).help(review.question).textSelection(.enabled)
            TagFlow {
                if let previous = review.previous {
                    InfoTag("Last accepted \(previous.accepted.formatted(date: .abbreviated, time: .shortened))",
                            symbol: "clock", color: .mutedInk)
                }
                InfoTag(review.model ?? "Text and links", color: .memoryInk)
                InfoTag("\(review.briefing.receipt.budget.formatted()) token budget", color: .iris)
            }
            if let fallback = review.briefing.receipt.fallback {
                Text(verbatim: fallback).foregroundStyle(.mutedInk).font(.callout)
            }
            if let reason = review.reset {
                explanation(reason)
            } else {
                changes
            }
            Text(review.previous == nil ? "Follow to save this question and fingerprints of today’s results." :
                    "Use this comparison to replace the previous set. Opening a result leaves your comparison unchanged.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func explanation(_ reason: MemoryFollowReview.Reason) -> some View {
        let message: String = switch reason {
        case .first: "These results will be the starting point for future checks."
        case .question: "The question or filter changed. This preview starts a new comparison."
        case .settings: "Memory permissions or settings changed. Check the current sources before starting a new comparison."
        case .retrieval: "The search method changed. Review these results as a fresh starting point."
        }
        return Label(message, systemImage: "info.circle").font(.callout)
            .fixedSize(horizontal: false, vertical: true).foregroundStyle(.memoryInk)
    }

    private var changes: some View {
        VStack(alignment: .leading, spacing: 8) {
            MemoryMeasurement("New to results", String(review.rows.filter { $0.difference == .arrived }.count))
            MemoryMeasurement("Revised or changed in status", String(review.rows.filter {
                $0.difference == .revised || $0.difference == .newConflict || $0.difference == .resolved
            }.count))
            MemoryMeasurement("Left the results", String(review.left.count))
            if !review.left.isEmpty {
                Text("Prior positions " + review.left.map { "#\($0)" }.joined(separator: ", "))
                    .monospacedDigit().font(.callout)
                Text("A source may have changed, become unavailable or fallen below the cutoff. Its previous text stays out of this review.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if review.reordered > 0 { MemoryMeasurement("Moved in ranking", String(review.reordered)) }
        }
    }

    private func detail(_ row: MemoryFollowReview.Row) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                InfoTag(row.difference.label, color: row.difference.color, dense: true)
                if row.selection.conflicting && row.difference != .newConflict {
                    InfoTag("Conflict", color: .coral, dense: true)
                }
                Spacer(minLength: 0)
                if let earlier = row.previousPosition, earlier != row.position {
                    Text("From #\(earlier)").font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                }
                Text("#\(row.position)").font(.callout.weight(.medium)).monospacedDigit().frame(width: 34, alignment: .trailing)
            }
            MemoryClaimRow(fact: row.fact) { desk.inspect(row.fact) }
            if let citation = row.fact.evidence.first {
                Text(verbatim: citation.previewText).lineLimit(3).foregroundStyle(.mutedInk)
                    .font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }.panel()
    }
}
