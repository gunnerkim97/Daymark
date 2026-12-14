import DaymarkCore
import SwiftUI

struct FigureWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var queue = false

    var body: some View {
        if model.enabled(.figures) {
            let records = model.items(FigureReview.self)
            if records.isEmpty {
                empty
            } else {
                WidgetProjection(key: model.stamp(FigureReview.self), compute: { FigureShelf(records) }) { shelf in
                    if shelf.items.isEmpty {
                        GlanceRecord("Show reviews", detail: "Check unreadable records", symbol: "exclamationmark.circle",
                                     color: .amber) { model.openFigures() }
                    } else if glance {
                        glanceView(shelf)
                    } else {
                        GeometryReader { area in
                            VStack(alignment: .leading, spacing: 9) {
                                header(shelf)
                                if queue {
                                    awaiting(shelf)
                                } else if area.size.width < 360 {
                                    compact(shelf)
                                } else {
                                    FigureColumns(summary: nil, widget: true)
                                    ForEach(shelf.items.prefix(3)) { item in
                                        Divider()
                                        FigureColumns(summary: item, widget: true)
                                    }
                                }
                                Spacer(minLength: 0)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var empty: some View {
        if glance {
            GlanceRecord("Compare figures", detail: "Add two passages", symbol: "plus", color: .tide) {
                model.go(.figures, section: .figureNew)
            }
        } else {
            VStack(alignment: .leading, spacing: 11) {
                Image(systemName: queue ? "text.magnifyingglass" : "number.square")
                    .font(.system(size: 23)).foregroundStyle(.tide)
                Text(queue ? "Find the next pair" : "Check both versions").font(.headline)
                Text(queue ? "Saved figures that need a decision will appear here." :
                        "Compare counts and units in two passages. Save the review to return here.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Button("Compare figures") { model.go(.figures, section: .figureNew) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func glanceView(_ shelf: FigureShelf) -> some View {
        if let item = shelf.items.first(where: { !$0.queue.isEmpty }), let row = item.queue.first {
            GlanceRecord(queue ? row.state : item.title, detail: queue ? item.title : row.location,
                         symbol: row.icon, color: row.tint) { open(row, in: item) }
                .help("Open the first figure to check in \(item.title)")
        } else {
            GlanceRecord("Reviews checked", detail: "Open saved comparisons", symbol: "checkmark.circle", color: .good) {
                model.openFigures()
            }
        }
    }

    private func header(_ shelf: FigureShelf) -> some View {
        HStack {
            Button { model.openFigures(filter: .pending) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(shelf.pending.formatted()).font(.system(size: 26, weight: .semibold))
                        .monospacedDigit().foregroundStyle(.tide)
                    Text(queue ? "Awaiting review" : "To check").font(.callout.weight(.medium)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Figures to check").accessibilityValue(shelf.pending.formatted())
            if !queue { IconButton("Compare passages", "plus") { model.go(.figures, section: .figureNew) } }
        }
    }

    private func compact(_ shelf: FigureShelf) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(shelf.items.prefix(2)) { item in
                Divider()
                Button { model.openFigures(item.id) } label: {
                    Text(verbatim: item.title).font(.callout.weight(.medium)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.title)
                HStack(spacing: 4) {
                    ForEach([FigureFilter.unmatched, .different, .pending], id: \.self) { type in
                        Button { model.openFigures(item.id, filter: type) } label: {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(type.title).font(.caption).foregroundStyle(.mutedInk)
                                Text(item.counts[type].formatted()).font(.callout.weight(.semibold))
                                    .foregroundStyle(item.counts[type] == 0 ? .mutedInk : type.color)
                                    .monospacedDigit()
                            }.frame(maxWidth: .infinity, alignment: .trailing).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(item.title + ", " + type.title)
                            .accessibilityValue(item.counts[type].formatted())
                    }
                }
            }
        }
    }

    private struct Choice: Identifiable {
        struct ID: Hashable { let review: UUID; let address: FigureAddress }
        let summary: FigureShelf.Summary
        let row: FigureRow
        var id: ID { ID(review: summary.id, address: row.id) }
    }
    private func choices(_ shelf: FigureShelf) -> [Choice] {
        var output = [Choice]()
        for item in shelf.items {
            for row in item.queue {
                output.append(.init(summary: item, row: row))
                if output.count == 3 { return output }
            }
        }
        return output
    }

    @ViewBuilder private func awaiting(_ shelf: FigureShelf) -> some View {
        if shelf.pending == 0 {
            VStack(alignment: .leading, spacing: 10) {
                Text("No figures awaiting review.").foregroundStyle(.mutedInk)
                Button("All reviews") { model.openFigures() }
            }.frame(maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                ForEach(choices(shelf)) { entry in
                    Divider()
                    Button { open(entry.row, in: entry.summary) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: entry.row.icon).foregroundStyle(entry.row.tint).frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: entry.summary.title).font(.callout.weight(.medium)).lineLimit(1)
                                Text(entry.row.location).font(.caption).monospacedDigit()
                                    .foregroundStyle(.mutedInk).lineLimit(1)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            InfoTag(entry.row.state, color: entry.row.tint, dense: true)
                        }.frame(height: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private func open(_ row: FigureRow, in item: FigureShelf.Summary) {
        model.go(.figures, id: item.id, section: .figureAt(row.id, item.revision, .pending))
    }
}
