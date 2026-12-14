import DaymarkCore
import SwiftUI

/// A briefing's size and relative cost are useful on a shared screen. Avoid
/// displaying any query, source title or personal statement in this variant.
struct MemoryActivityWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var body: some View {
        MemoryActivityBody(shelf: model.memoryShelf, glance: glance)
    }
}

private struct MemoryActivityBody: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var shelf: MemoryShelf
    let glance: Bool
    var body: some View {
        Group {
            if model.memoryPolicy?.enabled != true {
                Button("Choose sources", systemImage: "lock") { model.go(.memory, section: .memorySettings) }
            } else if let overview = shelf.overview, let latest = overview.receipts.first {
                if glance {
                    GlanceLabel("Last estimate", value: latest.estimatedTokens.formatted(), symbol: "doc.text",
                                color: .memoryInk) { model.go(.memory, section: .memoryReceipt(latest.id)) }
                        .help("Open the last retrieval, estimated at \(latest.estimatedTokens.formatted()) tokens")
                } else {
                    card(overview)
                }
            } else if shelf.updating {
                ProgressView().controlSize(.small)
            } else {
                if !glance {
                    EmptyPanel("No briefings yet", symbol: "rectangle.stack", message: "Search memory to inspect the selected evidence and its size.")
                        .frame(height: 125)
                }
                Button("Open memory", systemImage: "magnifyingglass") { model.go(.memory) }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ overview: MemoryOverview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { model.go(.memory, section: .memoryLog) } label: {
                let selected = overview.stats.estimatedTokens
                let baseline = overview.stats.baselineTokens
                let total = Double(max(1, selected, baseline))
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Est. tokens").font(.callout.weight(.semibold))
                        Spacer()
                        Text(selected.formatted()).font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.memoryInk).monospacedDigit()
                    }
                    meter(selected, total, .memoryInk)
                    HStack {
                        Text("All excerpts").foregroundStyle(.mutedInk)
                        Spacer()
                        Text(baseline.formatted()).monospacedDigit()
                    }.font(.caption)
                    meter(baseline, total, .mutedInk)
                }.lineLimit(1).minimumScaleFactor(0.78).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("Retrieval history")
                .accessibilityValue("\(overview.stats.estimatedTokens) estimated tokens compared with \(overview.stats.baselineTokens) for the complete set of indexed excerpts")
                .help("Compare all retained retrievals with their full source baselines")
            Divider()
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    Text("Recent").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Claims").frame(width: 43, alignment: .trailing)
                    Text("Est. tokens").frame(width: 65, alignment: .trailing)
                    Color.clear.frame(width: 10, height: 1)
                }.font(.caption).foregroundStyle(.mutedInk)
                ForEach(overview.receipts.prefix(3)) { row in
                    Button {
                        model.go(.memory, section: .memoryReceipt(row.id))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: row.session ? "bubble.left" : "magnifyingglass")
                                .frame(width: 14)
                            Text(row.session ? "Session" : "Search")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(row.selections.count.formatted()).foregroundStyle(.mutedInk)
                                .frame(width: 43, alignment: .trailing)
                            Text(row.estimatedTokens.formatted()).fontWeight(.medium).foregroundStyle(.memoryInk)
                                .frame(width: 65, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                .frame(width: 10)
                        }.font(.callout).monospacedDigit().frame(height: 22).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(row.session ? "Session" : "Search")
                        .accessibilityValue("\(row.selections.count) claims, \(row.estimatedTokens) estimated tokens, \(row.date.formatted())")
                        .help(row.date.formatted(date: .abbreviated, time: .standard))
                }
            }.lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
        }
    }

    private func meter(_ amount: Int, _ maximum: Double, _ color: Color) -> some View {
        GeometryReader { scope in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.12))
                Capsule().fill(color)
                    .frame(width: scope.size.width * Double(amount) / maximum)
            }
        }.frame(height: 4).accessibilityHidden(true)
    }
}
