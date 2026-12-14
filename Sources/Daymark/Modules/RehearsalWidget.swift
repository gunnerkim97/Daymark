import SwiftUI
import DaymarkCore

/// What can I practice now? The first card starts a bounded session and
/// the count links go to their respective queues, including zero results.
struct RehearsalWidget: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        RehearsalSnapshot { index in
            if index.rows.isEmpty {
                VStack(spacing: 12) {
                    EmptyPanel("Make a study card", symbol: ModuleID.rehearsal.symbol,
                               message: "Write a question or hide a phrase from a passage.")
                        .frame(height: 95)
                    Button("New card", systemImage: "plus") { model.go(.rehearsal, section: .rehearsalNew) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    HStack(spacing: 18) {
                        next(index)
                        if proxy.size.width >= 480 {
                            RehearsalForecast(rows: index.rows, today: index.today, selected: nil) { day in
                                model.go(.rehearsal, date: day, section: .rehearsalScope(.upcoming))
                            }.frame(width: min(370, proxy.size.width * 0.46))
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func next(_ index: RehearsalIndex) -> some View {
        let due = index.cards(.due)
        let checks = index.cards(.checkSource).count
        let proposals = index.cards(.proposals).count
        let later = index.cards(.upcoming)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Button { model.go(.rehearsal, section: .rehearsalScope(.due)) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(due.count.formatted()).font(.system(size: 25, weight: .semibold)).monospacedDigit()
                        Text("due").font(.system(size: 13, weight: .medium)).foregroundStyle(.mutedInk)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Show cards due today and earlier")
                    .accessibilityLabel("\(due.count) cards due")
                Spacer(minLength: 0)
                if checks > 0 { shortcut(.checkSource, checks) }
                else if proposals > 0 { shortcut(.proposals, proposals) }
                else { shortcut(.all, index.rows.count) }
            }.frame(height: 30)

            if let first = due.first {
                Button {
                    model.go(.rehearsal, id: first.id, section: .rehearsalStart)
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        RehearsalQuestion(prompt: first.card.prompt)
                            .font(.system(size: 15, weight: .medium)).lineSpacing(2)
                            .lineLimit(3).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        HStack(spacing: 7) {
                            Image(systemName: "play.fill").font(.system(size: 11))
                            Text("Start session").font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Image(systemName: "arrow.right")
                        }.foregroundStyle(Color.rehearsal)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(14).contentShape(Rectangle())
                    .background(Color.rehearsal.opacity(0.075), in: RoundedRectangle(cornerRadius: 13))
                    .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.rehearsal.opacity(0.20)))
                }
                .buttonStyle(.plain)
                .help("Start with this question")
                .background(alignment: .bottom) {
                    ForEach(1...2, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.rehearsal.opacity(i == 1 ? 0.19 : 0.11))
                            .frame(height: 9).padding(.horizontal, CGFloat(i) * 9)
                            .offset(y: CGFloat(i) * 4).accessibilityHidden(true)
                    }
                }.padding(.bottom, 9)
                if checks > 0 && proposals > 0 {
                    Button("Review \(proposals) proposed " + (proposals == 1 ? "card" : "cards")) {
                        model.go(.rehearsal, section: .rehearsalScope(.proposals))
                    }.buttonStyle(.plain).foregroundStyle(.brand).font(.callout)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if let row = later.first {
                        Text("Next practice").font(.callout).foregroundStyle(.mutedInk)
                        Button {
                            model.go(.rehearsal, date: row.card.due, section: .rehearsalScope(.upcoming))
                        } label: {
                            Label(row.card.due.formatted(.dateTime.weekday(.wide).month().day()), systemImage: "calendar")
                                .font(.headline).foregroundStyle(.tide)
                        }.buttonStyle(.plain)
                    } else {
                        Text("No cards scheduled").font(.headline)
                    }
                    if checks > 0 && proposals > 0 { shortcut(.proposals, proposals) }
                    else { Button("New card", systemImage: "plus") { model.go(.rehearsal, section: .rehearsalNew) } }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.canvas, in: RoundedRectangle(cornerRadius: 13))
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shortcut(_ scope: RehearsalIndex.Scope, _ count: Int) -> some View {
        let title = scope == .checkSource ? "Check source" : scope == .all ? (count == 1 ? "card" : "cards") :
            (count == 1 ? "proposal" : "proposals")
        let text = scope == .checkSource ? "\(title) \(count)" : "\(count) \(title)"
        return Button { model.go(.rehearsal, section: .rehearsalScope(scope)) } label: {
            InfoTag(text, symbol: scope.symbol, color: scope.tint, dense: true)
        }.buttonStyle(.plain).help(scope == .checkSource ? "Check missing or changed sources" : "Show \(scope.label.lowercased())")
    }
}

/// Counts are scheduled cards only. Today's due total lives next to this
/// chart so overdue items never appear as if scheduled for a future day.
struct RehearsalForecast: View {
    let rows: [RehearsalIndex.Row]
    let today: Date
    let selected: Date?
    let open: (Date) -> Void

    var body: some View {
        let starts = (1...7).map { Planner().addingDays($0, to: today) }
        let counts = Dictionary(grouping: rows.filter { $0.scope == .upcoming }, by: \.card.due).mapValues(\.count)
        VStack(alignment: .leading, spacing: 9) {
            Text("Cards due in the next 7 days").font(.system(size: 13, weight: .semibold))
            RehearsalBars(days: starts.map { ($0, counts[$0, default: 0]) }, selected: selected, unit: "card", open: open)
        }.frame(maxHeight: .infinity)
    }
}

struct RehearsalBars: View {
    let days: [(date: Date, count: Int)]
    let selected: Date?
    let unit: String
    let open: (Date) -> Void

    var body: some View {
        let maximum = max(1, days.map(\.count).max() ?? 0)
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(days, id: \.date) { entry in
                mark(entry.date, count: entry.count, maximum: maximum)
            }
        }.accessibilityElement(children: .contain)
    }

    private func mark(_ day: Date, count: Int, maximum: Int) -> some View {
        let title = day.formatted(.dateTime.weekday(.wide).month().day().year())
        let value = count == 1 ? "1 \(unit)" : "\(count) \(unit)s"
        let active = day == selected
        return Button { open(day) } label: {
            VStack(spacing: 5) {
                Text(count.formatted()).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    .minimumScaleFactor(0.74).monospacedDigit().foregroundStyle(active ? Color.rehearsal : .ink)
                GeometryReader { space in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 4).fill(.wash)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(active ? Color.rehearsal : Color.rehearsal.opacity(0.7))
                            .frame(height: max(0, space.size.height) * CGFloat(count) / CGFloat(maximum))
                    }.frame(width: min(23, space.size.width)).frame(maxWidth: .infinity)
                }
                Text(day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.rehearsal : .mutedInk)
                    .lineLimit(1).minimumScaleFactor(0.72)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain).help("\(title), \(value)")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title).accessibilityValue(value)
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
