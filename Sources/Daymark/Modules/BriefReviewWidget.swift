import DaymarkCore
import SwiftUI

struct BriefReviewWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var awaiting = false

    private var filter: BriefFilter { awaiting ? .awaiting : .missing }
    private var title: String { awaiting ? "Ready to check" : "Missing" }

    var body: some View {
        let inputs = model.briefInputs
        if inputs.records.isEmpty {
            content(BriefShelf(inputs: inputs))
        } else {
            WidgetProjection(key: inputs.key, compute: { BriefShelf(inputs: inputs) }) { shelf in
                content(shelf)
            }
        }
    }

    @ViewBuilder private func content(_ shelf: BriefShelf) -> some View {
        if shelf.items.isEmpty {
            if glance {
                GlanceRecord("New brief", detail: "Paste requirements", symbol: "plus", color: .writingInk) {
                    model.go(.briefReview, section: .briefNew)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: awaiting ? "checkmark.seal" : "text.badge.checkmark")
                        .font(.system(size: 23)).foregroundStyle(.writingInk)
                    Text(awaiting ? "Review a passage" : "Did the draft cover everything?")
                        .font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(awaiting ? "Linked wording waits here for your own check." : "Paste a request and link each part to the work that meets it.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    Button("New brief") { model.go(.briefReview, section: .briefNew) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        } else if glance {
            GlanceLabel(title, value: shelf.counts[filter].formatted(), symbol: filter.icon, color: filter.color) {
                model.showBrief(filter: filter)
            }
        } else {
            GeometryReader { area in
                let compact = area.size.width < 370
                VStack(alignment: .leading, spacing: 9) {
                    header(shelf.counts)
                    if awaiting {
                        queue(shelf)
                    } else {
                        overview(shelf, compact: compact)
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    private func header(_ counts: BriefCounts) -> some View {
        HStack(spacing: 6) {
            Button { model.showBrief(filter: filter) } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(counts[filter].formatted()).font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(filter.color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    Text(title).font(.callout.weight(.medium)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(counts[filter].formatted())
            if !awaiting {
                IconButton("New brief", "plus") { model.go(.briefReview, section: .briefNew) }
            }
        }
    }

    @ViewBuilder private func overview(_ shelf: BriefShelf, compact: Bool) -> some View {
        let items = shelf.items.sorted { $0.counts.missing > $1.counts.missing }
        if compact {
            VStack(spacing: 7) {
                ForEach(items.prefix(2)) { reading in
                    Divider()
                    Button { model.showBrief(reading.id) } label: {
                        Text(verbatim: reading.review.title).lineLimit(1).font(.callout.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(reading.review.title)
                    HStack(spacing: 4) {
                        ForEach(BriefFilter.metrics, id: \.self) { type in
                            Button { model.showBrief(reading.id, filter: type) } label: {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(type.label).font(.caption).lineLimit(1).foregroundStyle(.mutedInk)
                                    Text(reading.counts[type].formatted()).font(.callout.weight(.semibold))
                                        .monospacedDigit().foregroundStyle(type.color)
                                }.frame(maxWidth: .infinity, alignment: .trailing).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(reading.review.title + ", " + type.label)
                            .accessibilityValue(reading.counts[type].formatted())
                        }
                    }
                }
            }
        } else {
            let groups = items.prefix(3).flatMap(BriefDelivery.groups).sorted { $0.counts.missing > $1.counts.missing }
            VStack(spacing: 5) {
                BriefColumns(delivery: nil, dense: true)
                ForEach(groups.prefix(3)) { value in
                    Divider()
                    BriefColumns(delivery: value, dense: true)
                }
            }
        }
    }

    @ViewBuilder private func queue(_ shelf: BriefShelf) -> some View {
        if shelf.counts.awaiting == 0 {
            VStack(alignment: .leading, spacing: 9) {
                Text("No linked passages waiting for a check.").font(.callout)
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Button("Show briefs") { model.showBrief() }
            }.frame(maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                ForEach(queueItems(shelf)) { choice in
                    Divider()
                    Button { model.selectRequirement(choice.id, in: choice.brief) } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "link").foregroundStyle(.brand).frame(width: 15)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: choice.title).font(.callout.weight(.medium)).lineLimit(1)
                                    .help(choice.title)
                                Text(verbatim: choice.subtitle).lineLimit(1)
                                    .font(.caption).foregroundStyle(.mutedInk)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                .frame(width: 12)
                        }.frame(height: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private struct Choice: Identifiable {
        let id: UUID
        let title: String
        let subtitle: String
        let brief: UUID
    }

    private func queueItems(_ shelf: BriefShelf) -> [Choice] {
        var result = [Choice]()
        for reading in shelf.items {
            for row in reading.rows where row.matches(.awaiting) {
                let name = row.requirement.deliverable
                result.append(Choice(id: row.id, title: row.requirement.text,
                                     subtitle: name.isEmpty ? reading.review.title : name, brief: reading.id))
                if result.count == 3 { return result }
            }
        }
        return result
    }
}
