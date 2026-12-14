import SwiftUI
import DaymarkCore

private extension TogetherOption {
    var widgetDates: String {
        if Calendar.current.isDate(start, equalTo: last, toGranularity: .year) { return dates }
        return DaysText.date(start) + "–" + DaysText.date(last)
    }
}

struct DaysWidgetProjection: Sendable {
    struct Match: Sendable {
        let plan: TogetherPlan
        let span: TogetherOption
    }
    let next: Match?
    let comparison: [Match]

    init(_ plans: [TogetherPlan], schedule: TogetherSchedule) {
        var matches = [Match]()
        var pins = [Match]()
        for plan in plans {
            if Task.isCancelled { break }
            guard let board = TogetherBoard(plan: plan, schedule: schedule) else { continue }
            if let next = board.next { matches.append(Match(plan: plan, span: next)) }
            if pins.isEmpty, !plan.pins.isEmpty {
                pins = board.pins.map { Match(plan: plan, span: $0) }
            }
        }
        next = matches.min {
            let a = Self.rank($0.span), b = Self.rank($1.span)
            return a == b ? $0.span.start < $1.span.start : a < b
        }
        comparison = pins
    }

    private static func rank(_ span: TogetherOption) -> Int {
        switch span.state {
        case .clear: 0
        case .review: 1
        case .unchecked: 2
        case .past: 4
        default: 3
        }
    }
}

struct DaysTogetherWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var pins = false
    private struct Key: Equatable {
        let stamps: [UUID?]
        let clock: Date
        let enabled: Bool
        let calendar: Date?
        let covered: Set<Date>?
    }

    var body: some View {
        let plans = model.daysPlans
        Group {
            if plans.isEmpty { empty(new: true) }
            else {
                let schedule = model.daysSchedule(plans)
                let workStamps = schedule.checkWork ? [model.stamp(WorkItem.self), model.stamp(Project.self),
                    model.stamp(FocusSession.self), model.stamp(WorkHours.self), model.stamp(DispatchPlan.self)] : []
                let key = Key(stamps: [model.stamp(TogetherPlan.self)] + workStamps,
                              clock: model.now, enabled: schedule.checkWork, calendar: model.calendarConnection.lastRead,
                              covered: schedule.context.covered)
                WidgetProjection(key: key, compute: { DaysWidgetProjection(plans, schedule: schedule) }) { result in
                    if pins {
                        if let first = result.comparison.first { comparison(result.comparison, first: first) }
                        else { empty(new: false) }
                    } else if let next = result.next { upcoming(next) }
                    else { empty(new: false) }
                }
            }
        }
    }

    private func empty(new: Bool) -> some View {
        let title = new ? (pins ? "Try six days" : "Plan a break") : "Choose dates"
        let detail = new ? (pins ? "Compare two starts" : "Add two schedules") : "Pin up to two starts"
        return GlanceRecord(title, detail: detail, symbol: new && !pins ? "plus" : "pin", color: .daysInk) {
            model.go(.days, section: new ? (pins ? .daysTrial : .daysNew) : .main)
        }.frame(maxHeight: .infinity)
    }

    @ViewBuilder private func upcoming(_ result: DaysWidgetProjection.Match) -> some View {
        let option = result.span
        let plan = result.plan
        if glance {
            GlanceRecord(option.widgetDates, detail: option.state.rawValue, symbol: "sun.max", color: option.color) {
                model.go(.days, id: plan.id, date: option.start)
            }
        } else {
            GeometryReader { area in
                VStack(alignment: .leading, spacing: 9) {
                    Button { model.go(.days, id: plan.id, date: option.start) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: plan.title).lineLimit(1).foregroundStyle(.mutedInk).help(plan.title)
                            HStack {
                                Text(option.widgetDates).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                                    .minimumScaleFactor(0.78)
                                Spacer(minLength: 0)
                                InfoTag(option.state.rawValue, color: option.color, dense: true)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Open the selected start")
                    Divider()
                    HStack(alignment: .top, spacing: 14) {
                        Button { model.go(.days, id: plan.id, date: option.start) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                let more = area.size.width < 390 && option.leave.count > 4
                                ForEach(option.leave.prefix(more ? 3 : 6)) { row in
                                    HStack {
                                        Text(verbatim: row.person.name).lineLimit(1).help(row.person.name)
                                        Spacer(minLength: 0)
                                        Text("\(row.knownCost) / \(row.person.allowance) d")
                                            .foregroundStyle(row.fits ? Color.daysInk : row.costColor)
                                    }.accessibilityElement(children: .combine)
                                        .accessibilityValue(row.descriptionOfLeave)
                                }
                                if more { Text("+\(option.leave.count - 3) more").foregroundStyle(.mutedInk) }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("See leave against each allowance")
                        if area.size.width >= 390 { work(result, wide: true).frame(width: 165) }
                    }
                    Spacer(minLength: 0)
                    if area.size.width < 390 { work(result, wide: option.leave.count <= 2) }
                }.font(.system(size: 12.5)).monospacedDigit().frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    private func work(_ result: DaysWidgetProjection.Match, wide: Bool) -> some View {
        let option = result.span
        return Button { model.go(.days, id: result.plan.id, date: option.start, section: .daysImpact) } label: {
            VStack(spacing: 6) {
                quantity("Work", option.checked ? Display.minutes(option.minutes) : "Unchecked")
                if wide && option.checked {
                    quantity("Fixed blocks", "\(option.blocked)")
                    quantity("Deadlines", "\(option.due.count)")
                }
            }.foregroundStyle(.daysInk).padding(9).frame(maxWidth: .infinity)
                .background(.daysInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help("Review work and deadlines")
    }

    private func quantity(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 0)
            Text(verbatim: value).fontWeight(.semibold)
        }
    }

    @ViewBuilder private func comparison(_ matches: [DaysWidgetProjection.Match], first: DaysWidgetProjection.Match) -> some View {
        if glance {
            GlanceLabel("Pinned breaks", value: "\(matches.count)", symbol: "pin", color: .daysInk) {
                model.go(.days, id: first.plan.id, section: .daysCompare)
            }
        } else {
            GeometryReader { area in
                VStack(alignment: .leading, spacing: 8) {
                    Button { model.go(.days, id: first.plan.id, section: .daysCompare) } label: {
                        HStack {
                            Text(verbatim: first.plan.title).lineLimit(1).fontWeight(.medium).padding(.trailing, 4)
                            Spacer(minLength: 0)
                            Text("Compare").foregroundStyle(.daysInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Compare the pinned breaks in \(first.plan.title)")
                    Divider()
                    if area.size.width >= 375 {
                        wide(matches, first: first)
                    } else {
                        ForEach(matches, id: \.span.id) { match in
                            Button {
                                model.go(.days, id: first.plan.id, date: match.span.start, section: .daysImpact)
                            } label: {
                                VStack(spacing: 6) {
                                    HStack {
                                        Text(match.span.widgetDates).fontWeight(.semibold).lineLimit(1)
                                        Spacer(minLength: 0)
                                        InfoTag(match.span.state.rawValue, color: match.span.color, dense: true)
                                    }
                                    HStack {
                                        Text(match.span.knownCost == "1" ? "1 leave day" : "\(match.span.knownCost) leave days")
                                        Spacer(minLength: 0)
                                        Text(match.span.checked ? Display.minutes(match.span.minutes) + " work" : "Unchecked")
                                    }.foregroundStyle(.mutedInk)
                                }.padding(9).background(.canvas, in: RoundedRectangle(cornerRadius: 9))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).help("Review work for \(match.span.widgetDates)")
                        }
                    }
                    if matches.count < 2 {
                        Button("Pin another option") { model.go(.days, id: first.plan.id) }.buttonStyle(.link)
                    }
                }.font(.system(size: 12.5)).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func wide(_ matches: [DaysWidgetProjection.Match], first: DaysWidgetProjection.Match) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 3) {
            GridRow {
                Text("Leave days").foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading)
                ForEach(matches, id: \.span.id) { match in
                    Button(match.span.widgetDates) { model.go(.days, id: match.plan.id, date: match.span.start, section: .daysImpact) }
                        .buttonStyle(.link).lineLimit(1).help("Review work for \(match.span.widgetDates)")
                }
            }
            ForEach(first.plan.people.indices, id: \.self) { index in
                GridRow {
                    Text(verbatim: first.plan.people[index].name).lineLimit(1).help(first.plan.people[index].name)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(matches, id: \.span.id) { match in
                        let row = match.span.leave[index]
                        Text("\(row.knownCost) / \(row.person.allowance) d").foregroundStyle(row.costColor)
                    }
                }
            }
            GridRow {
                Text("Work").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(matches, id: \.span.id) { match in
                    Text(match.span.checked ? Display.minutes(match.span.minutes) : "—").fontWeight(.semibold)
                }
            }.foregroundStyle(.daysInk)
            if first.plan.people.count <= 3 {
                GridRow {
                    Text("Fixed blocks").frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(matches, id: \.span.id) { match in
                        Text(match.span.checked ? "\(match.span.blocked)" : "—")
                            .foregroundStyle(match.span.blocked > 0 ? Color.coral : .ink)
                    }
                }
                GridRow {
                    Text("Deadlines").frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(matches, id: \.span.id) { match in Text(match.span.checked ? "\(match.span.due.count)" : "—") }
                }
                if matches.count > 1 {
                    GridRow {
                        Text("Status").frame(maxWidth: .infinity, alignment: .leading)
                        ForEach(matches, id: \.span.id) { match in
                            InfoTag(match.span.state.rawValue, color: match.span.color, dense: true)
                        }
                    }
                }
            }
        }
    }
}
