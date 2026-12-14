import SwiftUI
import DaymarkCore

extension MemoryAtlasDay.Event.Kind {
    var atlasLabel: String {
        switch self {
        case .recorded: "Recorded"
        case .began: "Began"
        case .ended: "Ended"
        case .replaced: "Replaced"
        case .undated: "Undated"
        }
    }
    var atlasSymbol: String {
        switch self {
        case .recorded: "doc.text"
        case .began: "arrow.right.circle"
        case .ended: "stop.circle"
        case .replaced: "arrow.triangle.2.circlepath"
        case .undated: "calendar.badge.exclamationmark"
        }
    }
    var atlasColor: Color {
        switch self {
        case .recorded: .brand
        case .began: .good
        case .ended: .coral
        case .replaced: .amber
        case .undated: .mutedInk
        }
    }
}

struct AtlasHistory: View {
    let snapshot: MemoryAtlasSnapshot
    @Binding var selection: String?
    let width: CGFloat
    let action: (AtlasAction) -> Void
    @State private var eventID: String?

    private var days: [MemoryAtlasDay] { snapshot.days }
    private var index: Int {
        if let eventID, let i = days.firstIndex(where: { $0.events.contains { $0.id == eventID } }) { return i }
        if let selection, let i = days.firstIndex(where: { $0.events.contains { $0.fact.id == selection } }) { return i }
        return 0
    }

    var body: some View {
        if days.indices.contains(index) {
            let day = days[index]
            if let current = selected(day) {
                if let focus = snapshot.request.isolate {
                    let name = current.fact.object.id == focus ? current.fact.object.name : current.fact.subject.name
                    HStack {
                        Label(name, systemImage: "clock.arrow.circlepath").foregroundStyle(.brand)
                            .fontWeight(.medium).lineLimit(1).help(name)
                        Spacer()
                        Button("All history") { action(.timeline(nil, current.fact)) }.buttonStyle(.link).fixedSize()
                    }
                }
                AtlasFeature(width: width, item: current.fact, action: action) {
                    VStack(alignment: .leading, spacing: 15) {
                        AtlasTimeline(days: days, index: index, width: width) { chosen in
                            if let first = chosen.events.first { pick(first) }
                        }
                        Divider()
                        historyInfo(current)
                    }
                }
                .onAppear { pick(current) }
                AtlasRows(title: day.date == nil ? "Undated events" : "Events on this day", records: day.events.map { AtlasRecord(item: $0.fact, event: $0) },
                          selected: current.id, width: width, pageSize: 6,
                          choose: { if let event = $0.event { pick(event) } }, action: action)
            }
        }
    }

    private func selected(_ day: MemoryAtlasDay) -> MemoryAtlasDay.Event? {
        day.events.first { $0.id == eventID } ?? day.events.first { $0.fact.id == selection } ?? day.events.first
    }

    private func pick(_ event: MemoryAtlasDay.Event) {
        selection = event.fact.id
        eventID = event.id
    }

    @ViewBuilder
    private func historyInfo(_ current: MemoryAtlasDay.Event) -> some View {
        let fact = current.fact
        let successor = fact.supersededBy.flatMap { next in snapshot.facts.first { $0.id == next } }
        let predecessor = snapshot.facts.first { $0.supersededBy == fact.id }
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label(current.kind.atlasLabel, systemImage: current.kind.atlasSymbol)
                    .fontWeight(.semibold).foregroundStyle(current.kind.atlasColor)
                Spacer()
                if let date = current.date {
                    Text(date, format: .dateTime.month(.abbreviated).day().year()).fontWeight(.medium).monospacedDigit()
                }
            }
            if fact.validFrom != nil || fact.validUntil != nil {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 5) {
                    if let start = fact.validFrom { boundary("Valid from", start) }
                    if let end = fact.validUntil { boundary("Valid until", end) }
                }.font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
            } else {
                Text(current.kind == .undated ?
                     "The source has no recorded date." :
                     "This date comes from the source. The claim has no explicit validity window.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if let successor {
                follow("Replacement", target: successor, icon: "arrow.turn.down.right")
            } else if let predecessor {
                follow("Previous", target: predecessor, icon: "arrow.turn.up.left")
            } else if snapshot.request.isolate == nil {
                Button {
                    action(.timeline(fact.subject, fact))
                } label: {
                    Label("Trace \(fact.subject.name)", systemImage: "clock.arrow.circlepath").lineLimit(1)
                }.buttonStyle(.link).help("See when this entity appears in the history of your sources")
            }
        }
    }

    private func follow(_ title: String, target: MemoryFact, icon: String) -> some View {
        Button {
            if let day = days.first(where: { $0.events.contains { $0.fact.id == target.id } }),
               let replacement = day.events.first(where: { $0.fact.id == target.id }) { pick(replacement) }
        } label: {
            HStack {
                Label(title, systemImage: icon).fontWeight(.medium)
                Text(verbatim: target.object.name).lineLimit(1)
            }
        }.buttonStyle(.link).help(target.atlasStatement)
    }

    private func boundary(_ title: String, _ date: Date) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(title)
            Text(date, format: .dateTime.month(.abbreviated).day().year()).gridColumnAlignment(.trailing)
        }
    }
}

private struct AtlasTimeline: View {
    let days: [MemoryAtlasDay]
    let index: Int
    let width: CGFloat
    let pick: (MemoryAtlasDay) -> Void

    private var pageSize: Int { width < 475 ? 4 : (width < 660 ? 6 : 8) }
    private var start: Int { index / pageSize * pageSize }
    private var window: [MemoryAtlasDay] { Array(days.dropFirst(start).prefix(pageSize).reversed()) }
    private var maximum: Int { max(1, window.map(\.events.count).max() ?? 0) }

    var body: some View {
        let day = days[index]
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(fullDate(day.date)).font(.system(size: 15, weight: .semibold))
                    .monospacedDigit().accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                IconButton("Older dates", "chevron.left") {
                    pick(days[min(days.count - 1, start + pageSize)])
                }.disabled(start + pageSize >= days.count)
                IconButton("Newer dates", "chevron.right") {
                    pick(days[max(0, start - pageSize)])
                }.disabled(start == 0)
            }
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(window) { day in
                    column(day, selected: day.id == days[index].id)
                }
                if window.count < 4 { Spacer(minLength: 0) }
            }
            Text("Events by active day. Dates without records are skipped.")
                .font(.system(size: 11.5)).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fullDate(_ date: Date?) -> String {
        date?.formatted(.dateTime.month(.wide).day().year()) ?? "Date unavailable"
    }

    private func column(_ day: MemoryAtlasDay, selected: Bool) -> some View {
        let count = day.events.count
        let shade: Color = selected ? .brand : .tide
        let caption = day.date?.formatted(.dateTime.month(.abbreviated).day()) ?? "No date"
        return Button { pick(day) } label: {
            VStack(spacing: 7) {
                Text("\(count)").monospacedDigit().fontWeight(.semibold)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(shade.opacity(selected ? 0.95 : 0.48))
                    .frame(maxWidth: 32).frame(height: max(1, 90 * CGFloat(count) / CGFloat(maximum)))
                Text(caption).font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.9)
            }
            .foregroundStyle(selected ? Color.brand : .mutedInk)
            .frame(maxWidth: window.count < 4 ? 76 : .infinity)
            .frame(height: 151, alignment: .bottom)
            .padding(.vertical, 6)
            .background(selected ? Color.brand.opacity(0.075) : .clear, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(fullDate(day.date)). \(count) events")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("See \(count) events for \(fullDate(day.date))")
    }
}
