import DaymarkCore
import SwiftUI

extension BriefFilter {
    var label: String {
        switch self {
        case .all: "All"
        case .missing: "Missing"
        case .linked: "Linked"
        case .checked: "Checked"
        case .awaiting: "Ready to check"
        }
    }
    var color: Color {
        switch self {
        case .all: .ink
        case .missing: .amber
        case .linked, .awaiting: .brand
        case .checked: .good
        }
    }
    var icon: String {
        switch self {
        case .all: "list.bullet"
        case .missing: "circle.dashed"
        case .linked: "link"
        case .checked: "checkmark.circle.fill"
        case .awaiting: "circle.lefthalf.filled"
        }
    }
    static let metrics: [BriefFilter] = [.linked, .checked, .missing]
}

extension BriefReading.Row {
    var verdict: BriefFilter { check != nil ? .checked : passage != nil ? .linked : .missing }
}

extension BriefRequirement.Change {
    var label: String {
        switch self {
        case .added: "Added"
        case .edited: "Requirement changed"
        case .changedDraft: "Draft changed"
        case .ambiguous: "Repeated wording"
        case .newSource: "New source"
        case .relinked: "Relinked"
        case .shared: "Now shared"
        case .reopened: "Reopened"
        }
    }
}

extension BriefExcerpt.Hint {
    var label: String {
        switch self {
        case .name: "Delivery name"
        case .url: "URL"
        case .credit: "Credit wording"
        case .korean: "Korean text"
        case .words: "Shared words"
        case .copy: "Copies the request"
        case .promise: "Possible promise"
        }
    }
}

struct BriefMetrics: View {
    let counts: BriefCounts
    let selected: BriefFilter
    let open: (BriefFilter) -> Void

    var body: some View {
        HStack(spacing: 10) {
            ForEach(BriefFilter.metrics, id: \.self) { type in
                let active = selected == type
                Button { open(type) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: type.icon).foregroundStyle(type.color)
                            .frame(width: 17, alignment: .center)
                        Text(type.label).lineLimit(1).font(.callout.weight(.medium))
                        Spacer(minLength: 0)
                        Text(counts[type].formatted()).monospacedDigit().font(.system(size: 20, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.65)
                    }
                    .padding(.horizontal, 12).frame(maxWidth: .infinity).frame(height: 49)
                    .background(active ? type.color.opacity(0.09) : Color.paper,
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(active ? type.color : Color.line))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(type.label).accessibilityValue(counts[type].formatted())
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .help(type == .linked ? "Review all linked requirements, including checked ones" : "Show \(type.label.lowercased()) requirements")
            }
        }
    }
}

/// A delivery group is identified in a route by the first requirement ID.
/// This keeps typed delivery names out of navigation state.
struct BriefDelivery: Identifiable, Sendable {
    let brief: UUID
    let title: String
    let group: UUID?
    let name: String
    let counts: BriefCounts
    var id: UUID { group ?? brief }

    init(reading: BriefReading, group: BriefReading.Group? = nil) {
        brief = reading.id
        title = reading.review.title
        if let group {
            self.group = group.anchor
            name = group.name.isEmpty ? "General" : group.name
            counts = group.counts
        } else {
            self.group = nil
            name = ""
            counts = reading.counts
        }
    }

    static func groups(_ reading: BriefReading) -> [Self] {
        let groups = reading.groups
        guard groups.count > 1 || groups.first?.name.isEmpty == false else { return [Self(reading: reading)] }
        return groups.map { Self(reading: reading, group: $0) }
    }
}

struct BriefColumns: View {
    @EnvironmentObject private var model: Workspace
    let delivery: BriefDelivery?
    var dense = false
    var withinBrief = false

    private var width: CGFloat { dense ? 55 : 74 }

    var body: some View {
        HStack(spacing: dense ? 4 : 10) {
            if let delivery {
                Button { model.showBrief(delivery.brief, group: delivery.group) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: delivery.name.isEmpty ? delivery.title : delivery.name)
                            .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail)
                        if !delivery.name.isEmpty && !withinBrief {
                            Text(verbatim: delivery.title).font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 29).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(delivery.name.isEmpty ? delivery.title : delivery.name + "\n" + delivery.title)
            } else {
                Text(withinBrief ? "Delivery" : "Brief or delivery").font(.caption)
                    .foregroundStyle(.mutedInk).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(BriefFilter.metrics, id: \.self) { type in
                Group {
                    if let delivery {
                        let count = delivery.counts[type]
                        Button { model.showBrief(delivery.brief, filter: type, group: delivery.group) } label: {
                            Text(count.formatted()).monospacedDigit().font(.callout.weight(.semibold))
                                .foregroundStyle(count == 0 ? Color.mutedInk : type.color)
                                .frame(width: width, alignment: .trailing)
                                .frame(minHeight: 29).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel([delivery.title, delivery.name, type.label].filter { !$0.isEmpty }.joined(separator: ", "))
                        .accessibilityValue(count.formatted())
                        .help("Show \(type.label.lowercased()) requirements")
                    } else {
                        Text(type.label).font(.caption).foregroundStyle(.mutedInk)
                            .frame(width: width, alignment: .trailing)
                    }
                }
            }
        }.lineLimit(1)
    }
}

struct BriefNotice: View {
    let text: String
    var symbol = "info.circle"
    var color: Color = .mutedInk

    init(_ text: String, symbol: String = "info.circle", color: Color = .mutedInk) {
        self.text = text
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        Label { Text(verbatim: text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: symbol) }
            .font(.callout).foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
