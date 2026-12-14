import SwiftUI
import DaymarkCore

// Unknown days yield a lower bound. The dashboard and page must never
// present a missing answer as a free day.
extension TogetherLeave {
    var knownCost: String {
        if unknown == 0 { return String(cost) }
        return cost == 0 ? "?" : "≥\(cost)"
    }
    var costColor: Color {
        if over > 0 || busy > 0 { return .coral }
        return unknown > 0 ? .amber : .ink
    }
    var descriptionOfLeave: String {
        "\(cost) known leave days of \(person.allowance), \(busy) busy, \(unknown) unknown"
    }
}

extension TogetherOption {
    var knownCost: String {
        if unknown == 0 { return String(cost) }
        return cost == 0 ? "?" : "≥\(cost)"
    }
}

struct DaysOptions: View {
    @EnvironmentObject private var model: Workspace
    let board: TogetherBoard
    let span: TogetherOption
    let inspect: (Date) -> Void
    @State private var filter = Filter.all
    @State private var wide = false
    private enum Filter: String, CaseIterable {
        case all = "All starts", fits = "Within leave", clear = "Clear dates"
    }

    private var rows: [TogetherOption] {
        switch filter {
        case .all: board.options
        case .fits: board.options.filter { !$0.expired && $0.leave.allSatisfy(\.fits) && $0.blocked == 0 }
        case .clear: board.options.filter { $0.state == .clear }
        }
    }

    private func concern(_ option: TogetherOption) -> String {
        if let person = option.leave.first(where: { $0.over > 0 }) {
            let extra = person.over == 1 ? "one more day" : "\(person.over) more days"
            return person.person.name + (person.person.name.lowercased() == "you" ? " need " : " needs ") + extra
        }
        if let person = option.leave.first(where: { $0.busy > 0 }) {
            return person.person.name + (person.person.name.lowercased() == "you" ? " are busy" : " is busy")
        }
        if let person = option.leave.first(where: { $0.unknown > 0 }) { return "Check " + person.person.name + "’s dates" }
        if let fixed = option.work.first(where: { $0.lock != nil }) { return fixed.title }
        if let due = option.unresolvedDue.first { return due.title }
        return option.work.first?.title ?? option.due.first?.title ?? "—"
    }

    var body: some View {
        VStack(spacing: 7) {
            HStack {
                Text(span.dates).font(.headline).lineLimit(1)
                InfoTag(span.state.rawValue, color: span.color, dense: true)
                Spacer(minLength: 0)
                Button("Review work") { inspect(span.start) }
                DaysPinButton(plan: board.plan, start: span.start)
            }
            HStack {
                Picker("Find breaks", selection: $filter) {
                    ForEach(Filter.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
                }.labelsHidden().fixedSize().controlSize(.small)
                    .frame(width: wide ? 175 : nil, alignment: .leading)
                if wide { Text("What to check").frame(maxWidth: .infinity, alignment: .leading) }
                else { Spacer(minLength: 0) }
                Text("Result").frame(width: 94, alignment: .leading)
                Text("Leave").frame(width: 45, alignment: .trailing).help("Total leave days for everyone")
                Text("Work").frame(width: 66, alignment: .trailing)
                Text("Due").frame(width: 34, alignment: .trailing)
                Text("Pin").frame(width: 27)
            }.foregroundStyle(.mutedInk).font(.caption)
            if rows.isEmpty {
                Text("No matching starts. Check the other dates for conflicts or missing information.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
            }
            ForEach(rows) { option in
                Divider()
                HStack {
                    Button { model.location.date = option.start } label: {
                        HStack {
                            HStack(spacing: 5) {
                                Image(systemName: "checkmark").foregroundStyle(.daysInk)
                                    .opacity(option.start == span.start ? 1 : 0).accessibilityHidden(true)
                                Text(option.dates).fontWeight(option.start == span.start ? .semibold : .regular)
                                    .lineLimit(1).minimumScaleFactor(0.85)
                            }.frame(width: wide ? 175 : nil, alignment: .leading)
                                .frame(maxWidth: wide ? 175 : .infinity, alignment: .leading)
                            if wide {
                                Text(verbatim: concern(option)).lineLimit(1).foregroundStyle(.mutedInk)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            InfoTag(option.state.rawValue, color: option.color, dense: true)
                                .frame(width: 94, alignment: .leading)
                            Text(option.knownCost).frame(width: 45, alignment: .trailing)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Select \(option.dates)")
                    .accessibilityLabel("Select \(option.dates), \(option.state.rawValue)")
                    .accessibilityValue("\(option.cost) known leave days, \(option.unknown) unknown")
                    Button { inspect(option.start) } label: {
                        HStack {
                            Text(option.checked ? Display.minutes(option.minutes) : "—")
                                .frame(width: 66, alignment: .trailing)
                            Text(option.checked ? "\(option.due.count)" : "—")
                                .frame(width: 34, alignment: .trailing)
                        }.foregroundStyle(.daysInk).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Review work and deadlines for \(option.dates)")
                    DaysPinButton(plan: board.plan, start: option.start)
                }
            }
            HStack {
                Button(board.plan.followsHours ? "Planner hours" : "Manual patterns") { model.location.section = .daysImpact }
                    .buttonStyle(.link).help("Check which assumptions were used")
                Spacer()
                Text("Leave is the total for everyone.").foregroundStyle(.mutedInk)
            }.font(.caption)
        }.monospacedDigit().panel(padding: 14)
            .onGeometryChange(for: Bool.self) { $0.size.width >= 660 } action: { wide = $0 }
    }
}

struct DaysComparison: View {
    @EnvironmentObject private var model: Workspace
    let board: TogetherBoard
    let inspect: (Date) -> Void

    var body: some View {
        let pins = board.pins
        let moves = pins.map { board.preview(start: $0.start) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Pinned dates").font(.headline)
                Spacer()
                Button("Find breaks") { model.location.section = .main }
            }
            if pins.count < 2 {
                Text("Pin two starts in Options to compare leave and work. Pins keep their dates when schedules change.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if !pins.isEmpty {
                Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        title("Break")
                        ForEach(pins) { option in
                            Button { inspect(option.start) } label: {
                                Text(option.dates).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.8)
                                    .foregroundStyle(.daysInk)
                            }.buttonStyle(.plain).help("Review \(option.dates)")
                        }
                    }
                    GridRow {
                        title("Status")
                        ForEach(pins) { option in InfoTag(option.state.rawValue, color: option.color, dense: true) }
                    }
                    Divider()
                    ForEach(board.plan.people.indices, id: \.self) { row in
                        GridRow {
                            title(board.plan.people[row].name)
                            ForEach(pins) { option in
                                let leave = option.leave[row]
                                HStack(spacing: 6) {
                                    if leave.busy > 0 { Image(systemName: "lock").foregroundStyle(.coral).help("Busy") }
                                    Text("\(leave.knownCost) / \(leave.person.allowance) d")
                                        .foregroundStyle(leave.costColor)
                                }.accessibilityElement(children: .combine)
                                    .accessibilityValue(leave.descriptionOfLeave)
                            }
                        }
                    }
                    Divider()
                    number("Work to move", pins) { $0.checked ? Display.minutes($0.minutes) : "—" }
                    number("Fixed blocks", pins) { $0.checked ? "\($0.blocked)" : "—" }
                    number("Deadlines", pins) { $0.checked ? "\($0.due.count)" : "—" }
                    GridRow {
                        title("Moves found")
                        ForEach(moves.indices, id: \.self) { index in
                            Text(searched(pins[index], moves[index]) ? "\(moves[index].changes.count)" : "—")
                        }
                    }
                    GridRow {
                        title("Only late slots")
                        ForEach(moves.indices, id: \.self) { index in
                            let minutes = moves[index].lateMinutes
                            Text(searched(pins[index], moves[index]) ? Display.minutes(minutes) : "—")
                                .foregroundStyle(minutes > 0 ? Color.coral : .ink)
                        }
                    }
                    Divider()
                    GridRow {
                        title("First choice")
                        ForEach(pins) { option in
                            HStack(spacing: 6) {
                                let preferred = board.plan.pins.contains { $0.start == option.start && $0.preferred }
                                Button(preferred ? "Chosen" : "Choose", systemImage: preferred ? "star.fill" : "star") {
                                    var draft = board.plan
                                    for index in draft.pins.indices {
                                        draft.pins[index].preferred = !preferred && draft.pins[index].start == option.start
                                    }
                                    model.changedDays(board.plan, to: draft, message: preferred ? "Choice cleared" : "First choice saved")
                                }.controlSize(.small).help("Set or clear your tentative first choice")
                                DaysPinButton(plan: board.plan, start: option.start)
                            }
                        }
                    }
                }
                .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                Text("Leave shows days needed against each limit. Late slots count work with an opening only after its deadline in this search. No task will move past a deadline.")
                    .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ForEach(pins.indices, id: \.self) { index in
                    let option = pins[index]
                    let preview = moves[index]
                    Button { inspect(option.start) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(option.dates).fontWeight(.semibold)
                                Text(verbatim: detail(option, preview))
                                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(10).background(.canvas, in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }.panel(padding: 16)
    }

    private func searched(_ option: TogetherOption, _ moves: TogetherMoves) -> Bool {
        option.checked && (option.work.isEmpty || !moves.changes.isEmpty || !moves.unresolved.isEmpty)
    }

    private func detail(_ option: TogetherOption, _ moves: TogetherMoves) -> String {
        if let fixed = option.work.first(where: { $0.lock != nil }) {
            return "“" + fixed.title + "” stays fixed on " + (fixed.day.map(DaysText.date) ?? "these dates")
        }
        if let warning = moves.warning { return warning }
        if !moves.unresolved.isEmpty { return "\(moves.unresolved.count) without a suitable time" }
        if let change = moves.changes.first {
            return "“" + change.before.title + "” could move to " + DaysText.time(change.after.day, change.after.minute)
        }
        if let deadline = option.due.first { return "Finish " + deadline.title + " before leaving" }
        return "Review dates and availability"
    }

    private func title(_ name: String) -> some View {
        Text(verbatim: name).lineLimit(1).help(name).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func number(_ name: String, _ pins: [TogetherOption], value: @escaping (TogetherOption) -> String) -> some View {
        GridRow {
            title(name)
            ForEach(pins) { option in Text(value(option)) }
        }
    }
}
