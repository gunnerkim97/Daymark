import DaymarkCore
import SwiftUI

/// All rows use the same column widths. A dotted corner means a dated override.
struct DaysGrid: View {
    let board: TogetherBoard
    let span: TogetherOption
    var showWork = true
    let select: (Date) -> Void
    let edit: (TogetherPlan) -> Void
    @State private var offset = 0
    @FocusState private var cursor: Cell?
    private struct Cell: Hashable { let row: Int; let index: Int }
    private var plan: TogetherPlan { board.plan }
    private var page: Range<Int> {
        let first = min(offset, max(0, board.days.count - 7))
        return first..<min(first + 7, board.days.count)
    }
    private var workRow: Bool { showWork && board.schedule.checkWork }
    private var height: CGFloat { 39 + CGFloat(plan.people.count) * 36 + (workRow ? 24 : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                if let first = page.first, let last = page.last {
                    Text(DaysText.dates(board.days[first].date, board.days[last].date))
                        .font(.headline).lineLimit(1)
                    if Calendar.current.isDate(board.days[first].date, equalTo: board.days[last].date, toGranularity: .year) {
                        Text(board.days[first].date, format: .dateTime.year()).foregroundStyle(.mutedInk)
                    }
                }
                Spacer(minLength: 4)
                if board.days.count > 7 {
                    IconButton("Previous days", "chevron.left") { offset = max(0, page.lowerBound - 7) }
                        .disabled(page.lowerBound == 0)
                    IconButton("Next days", "chevron.right") { offset = min(board.days.count - 7, page.upperBound) }
                        .disabled(page.upperBound == board.days.count)
                }
                InfoTag("\(plan.length)-day break", color: .daysInk, dense: true)
            }.frame(height: 24)
            GeometryReader { area in
                let left = min(172, max(78, area.size.width * 0.205))
                let space = CGFloat(page.count + 1) * 4
                let width = max(20, (area.size.width - left - 76 - space) / CGFloat(page.count))
                VStack(spacing: 4) {
                    heading(left: left, width: width)
                    ForEach(plan.people.indices, id: \.self) { row in
                        line(row, left: left, width: width)
                    }
                    if workRow { commitments(left: left, width: width) }
                }
            }.frame(height: height)
            HStack(spacing: 13) {
                ForEach(TogetherMark.allCases, id: \.self) { mark in
                    Label(mark.label, systemImage: mark.symbol).foregroundStyle(mark.color)
                }
                Spacer(minLength: 0)
                Label("Override", systemImage: "circle.fill").foregroundStyle(.mutedInk)
                    .imageScale(.small).help("A dated exception overrides the weekly pattern")
            }.font(.caption).lineLimit(1)
        }
        .monospacedDigit()
        .onChange(of: span.start, initial: true) { _, date in
            let first = board.days.firstIndex { $0.date == date } ?? 0
            if !page.contains(first) || offset > max(0, plan.count - 7) {
                offset = min(first, max(0, plan.count - 7))
            }
        }
    }

    private func heading(left: CGFloat, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text("Start date").font(.caption).foregroundStyle(.mutedInk)
                .frame(width: left, alignment: .leading)
            ForEach(page, id: \.self) { index in
                let date = board.days[index].date
                let selected = (span.start...span.last).contains(date)
                let valid = index < board.options.count
                let label = VStack(spacing: 1) {
                        Text(date, format: .dateTime.weekday(.abbreviated)).font(.system(size: 10.5))
                            .lineLimit(1).minimumScaleFactor(0.8)
                        Text(date, format: .dateTime.day()).font(.system(size: 13, weight: .semibold))
                    }
                    .frame(width: width, height: 34)
                    .foregroundStyle(selected ? Color.daysInk : .mutedInk)
                    .background(selected ? Color.daysInk.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 7))
                    .overlay(alignment: .bottom) {
                        if span.start == date { Capsule().fill(.daysInk).frame(width: min(21, width), height: 2) }
                    }
                    .contentShape(Rectangle())
                if valid {
                    Button { choose(index) } label: { label }
                        .buttonStyle(.plain).help("Start here or drag across dates")
                        .accessibilityLabel("Start " + date.formatted(date: .complete, time: .omitted))
                        .accessibilityValue(selected ? "Selected" : "")
                } else {
                    label.help("Too few days left to start here")
                        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                        .accessibilityValue(selected ? "Selected" : "")
                }
            }
            Text("Leave / limit").font(.caption).foregroundStyle(.mutedInk)
                .frame(width: 76, alignment: .trailing)
        }.simultaneousGesture(drag(left: left, width: width, fromCell: false))
    }

    private func line(_ row: Int, left: CGFloat, width: CGFloat) -> some View {
        let person = plan.people[row]
        let leave = span.leave[row]
        let limit = Binding(get: { person.allowance }, set: { value in
            var next = plan
            next.people[row].allowance = value
            edit(next)
        })
        return HStack(spacing: 4) {
            Text(verbatim: person.name).fontWeight(.medium).lineLimit(1).help(person.name)
                .frame(width: left, alignment: .leading)
            ForEach(page, id: \.self) { index in
                cell(.init(row: row, index: index), width: width)
            }
            HStack(spacing: 3) {
                Text(leave.knownCost).lineLimit(1).minimumScaleFactor(0.78).fontWeight(.semibold).foregroundStyle(leave.costColor)
                    .frame(width: 19, alignment: .trailing)
                Text("/").foregroundStyle(.mutedInk)
                Text("\(person.allowance)").frame(width: 19, alignment: .trailing)
                Stepper("Leave allowance for \(person.name)", value: limit, in: 0...31).labelsHidden().controlSize(.small)
                    .accessibilityValue("\(person.allowance) days")
            }
            .frame(width: 76, alignment: .trailing)
            .help(person.name + "\n" + leave.descriptionOfLeave + "\nAdjust the leave limit here.")
        }.frame(height: 32).simultaneousGesture(drag(left: left, width: width, fromCell: true))
    }

    private func cell(_ cell: Cell, width: CGFloat) -> some View {
        let person = plan.people[cell.row], day = board.days[cell.index]
        let mark = day.marks[cell.row]
        let custom = person.exception(on: day.date) != nil
        let selected = (span.start...span.last).contains(day.date)
        let title = person.name + "  " + day.date.formatted(date: .abbreviated, time: .omitted)
        return Button {
            cursor = cell
            set(mark.next, at: cell)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: mark.symbol)
                if width >= 65 { Text(mark.label) }
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(mark.color)
            .frame(width: width, height: 30)
            .background(mark.color.opacity(selected ? 0.14 : 0.055), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(selected ? mark.color.opacity(0.38) : .clear))
            .overlay(alignment: .topTrailing) {
                if custom { Circle().fill(mark.color).frame(width: 4, height: 4).padding(4) }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(mark.label + (custom ? ", override" : ""))
        .help(title + "\n" + mark.label + "\nClick to cycle. Use F, W, B or U to mark. R resets.")
        .contextMenu {
            ForEach(TogetherMark.allCases, id: \.self) { value in
                Button(value.label, systemImage: value.symbol) { set(value, at: cell) }
            }
            Divider()
            Button("Restore weekly pattern") { set(nil, at: cell) }.disabled(!custom)
            Button("Start break here") { choose(cell.index) }.disabled(cell.index >= board.options.count)
        }
        .focusable().focused($cursor, equals: cell)
        .onKeyPress { key in handle(key, at: cell) }
    }

    private func handle(_ key: KeyPress, at cell: Cell) -> KeyPress.Result {
        guard key.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        switch key.characters.lowercased() {
        case "f": set(.free, at: cell)
        case "w": set(.work, at: cell)
        case "b": set(.busy, at: cell)
        case "u", "?": set(.unknown, at: cell)
        case "r": set(nil, at: cell)
        default:
            var row = cell.row, index = cell.index
            switch key.key {
            case .leftArrow: index -= 1
            case .rightArrow: index += 1
            case .upArrow: row -= 1
            case .downArrow: row += 1
            case .return: choose(index)
            default: return .ignored
            }
            guard board.days.indices.contains(index), plan.people.indices.contains(row) else { return .handled }
            if !page.contains(index) { offset = min(index, max(0, plan.count - 7)) }
            cursor = .init(row: row, index: index)
        }
        return .handled
    }

    private func set(_ mark: TogetherMark?, at cell: Cell) {
        var next = plan
        next.people[cell.row].mark(mark, on: board.days[cell.index].date)
        edit(next)
    }

    private func choose(_ index: Int) {
        guard board.options.indices.contains(index) else { return }
        select(board.options[index].start)
    }

    private func drag(left: CGFloat, width: CGFloat, fromCell: Bool) -> some Gesture {
        DragGesture(minimumDistance: 5).onChanged { gesture in
            guard gesture.startLocation.x >= left, gesture.startLocation.x <= left + (width + 4) * CGFloat(page.count) else { return }
            func index(_ x: CGFloat) -> Int { page.lowerBound + Int((x - left - 4) / (width + 4)) }
            // Sweep over a person's dates in either direction. Dragging the
            // heading instead scrubs the start without changing the length.
            let current = index(gesture.location.x)
            let first = fromCell ? min(index(gesture.startLocation.x), current) : current
            choose(min(max(0, first), board.options.count - 1))
        }
    }

    private func commitments(left: CGFloat, width: CGFloat) -> some View {
        HStack(spacing: 4) {
            Text("Blocks").frame(width: left, alignment: .leading)
            ForEach(page, id: \.self) { index in
                let day = board.days[index]
                Text(day.checked ? "\(day.work.count)" : "—")
                    .foregroundStyle(day.work.contains { $0.lock != nil } ? Color.coral : .mutedInk)
                    .frame(width: width)
                    .accessibilityLabel("\(DaysText.date(day.date)) commitments")
                    .accessibilityValue(day.checked ? "\(day.work.count)" : "Unchecked")
            }
            Text(Display.minutes(span.minutes)).frame(width: 76, alignment: .trailing)
                .help("Estimated work that overlaps the selected dates")
        }.font(.caption).foregroundStyle(.mutedInk).frame(height: 20)
    }
}
