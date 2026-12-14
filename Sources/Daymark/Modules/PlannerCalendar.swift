import SwiftUI
import DaymarkCore

struct PlannerTimeline: View {
    @EnvironmentObject private var model: Workspace
    let date: Date
    let week: Bool
    let hours: Range<Int>
    let scroll: PlannerScrollTarget?
    let tints: [UUID: Color]
    let actions: PlannerActions
    private let planner = Planner()
    private let axis: CGFloat = 54
    private let hourHeight: CGFloat = 64
    private var scale: CGFloat { hourHeight / 60 }

    var body: some View {
        let days = planner.days(starting: planner.weekStart(containing: date), count: 7, tasks: model.planningTasks)
        let visible = week ? days : days.filter { planner.calendar.isDate($0.date, inSameDayAs: date) }
        VStack(spacing: 0) {
            weekStrip(days)
            PlannerSummary(days: visible, hours: hours, actions: actions)
            Rectangle().fill(.line).frame(height: 1)
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    HStack(alignment: .top, spacing: 0) {
                        axisLabels
                        ForEach(visible) { day in
                            PlannerTrack(day: day, week: week, hours: rule(day.date), scale: scale, now: model.now,
                                         tints: tints, actions: actions)
                        }
                    }
                    .frame(height: hourHeight * 24)
                    .padding(.top, 13).padding(.bottom, 28)
                    .padding(.trailing, 9)
                }
                .defaultScrollAnchor(UnitPoint(x: 0, y: 0.44))
                .onChange(of: date, initial: true) { _, _ in
                    jump(reader, to: preferredMinute(visible))
                }
                .onChange(of: week) { _, _ in jump(reader, to: preferredMinute(visible)) }
                .onChange(of: scroll) { _, target in if let target { jump(reader, to: target.minute) } }
            }
        }
    }

    private func rule(_ date: Date) -> WorkHoursDay {
        model.weeklyHours?.hours(on: date) ?? WorkHoursDay(start: hours.lowerBound, end: hours.upperBound)
    }

    private func preferredMinute(_ visible: [PlannerDay]) -> Int {
        if let today = visible.first(where: { planner.calendar.isDate($0.date, inSameDayAs: model.now) }) {
            let minute = planner.minute(of: model.now)
            if let current = today.blocks.first(where: { $0.end >= minute && !$0.item.isDone }) {
                return max(current.start, minute)
            }
            if rule(today.date).intervals.contains(where: { $0.contains(minute) }) { return minute }
        }
        return visible.compactMap { $0.blocks.first(where: { $0.end - $0.start < 1440 })?.start }.min() ?? rule(date).start
    }

    private func jump(_ proxy: ScrollViewProxy, to minute: Int) {
        let hour = max(0, min(23, minute / 60 - 1))
        DispatchQueue.main.async { proxy.scrollTo(hour, anchor: UnitPoint(x: 0, y: 0.075)) }
    }

    private var axisLabels: some View {
        VStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                Text(Display.time(hour * 60))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.mutedInk)
                    .frame(width: axis - 10, height: hourHeight, alignment: .topTrailing)
                    .offset(y: -7).padding(.trailing, 10)
                    .id(hour)
            }
        }.accessibilityHidden(true)
    }

    private func weekStrip(_ dates: [PlannerDay]) -> some View {
        HStack(spacing: 0) {
            if week {
                Text("W\(planner.calendar.component(.weekOfYear, from: date))")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.mutedInk)
                    .frame(width: axis)
            }
            ForEach(dates) { day in
                let selected = planner.calendar.isDate(day.date, inSameDayAs: date)
                let today = planner.calendar.isDate(day.date, inSameDayAs: model.now)
                Button { actions.openDay(day.date) } label: {
                    VStack(spacing: 3) {
                        Text(day.date, format: .dateTime.weekday(.abbreviated))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(today || selected ? Color.brand : .mutedInk)
                        Text(day.date, format: .dateTime.day())
                            .font(.system(size: 16, weight: today || selected ? .bold : .medium).monospacedDigit())
                            .foregroundStyle(selected || today ? Color.brand : .ink)
                        PlannerLoadBar(minutes: day.bookedMinutes, capacity: model.prefs.dailyMinutes,
                                       conflict: day.conflictMinutes > 0)
                            .frame(width: 26, height: 3).padding(.top, 1)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 7)
                    .background(selected ? Color.brand.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
                .accessibilityValue("\(Display.minutes(day.bookedMinutes)) booked" + (today ? ", today" : ""))
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help("\(day.date.formatted(date: .complete, time: .omitted))\n\(Display.minutes(day.bookedMinutes)) booked")
            }
        }
        .padding(.leading, week ? 0 : 12)
        .padding(.trailing, week ? 9 : 12)
        .padding(.top, 10)
    }
}

private struct PlannerSummary: View {
    @AppStorage(PlannerPreference.gap) private var gap = 0
    @EnvironmentObject private var model: Workspace
    let days: [PlannerDay]
    let hours: Range<Int>
    let actions: PlannerActions
    private let planner = Planner()

    var body: some View {
        let booked = days.reduce(0) { $0 + $1.bookedMinutes }
        let problems = days.flatMap(\.blocks).filter { $0.hasConflict || $0.isLate }
        let due = days.flatMap(\.due)
        HStack(spacing: 10) {
            Label(booked == 0 ? "No blocks yet" : "\(Display.minutes(booked)) booked", systemImage: "clock")
                .lineLimit(1).foregroundStyle(.mutedInk)
            if !problems.isEmpty {
                Menu {
                    if problems.contains(where: \.hasConflict) {
                        Section("Overlap") {
                            ForEach(Array(problems.filter(\.hasConflict).enumerated()), id: \.offset) { _, block in
                                Button(block.item.title) { actions.position(block.item) }
                            }
                        }
                    }
                    if problems.contains(where: \.isLate) {
                        Section("After deadline") {
                            ForEach(Array(problems.filter(\.isLate).enumerated()), id: \.offset) { _, block in
                                Button(block.item.title) { actions.position(block.item) }
                            }
                        }
                    }
                } label: {
                    Label("Check times", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.amber)
                }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden)
            } else if !due.isEmpty {
                Menu {
                    ForEach(due) { item in Button(item.title) { actions.edit(item) } }
                } label: {
                    Label("\(due.count) due", systemImage: "flag")
                }.menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden)
            }
            Spacer(minLength: 0)
            if let first = days.first {
                if !model.calendarConnection.ready(for: first.date, days: days.count) {
                    Text(model.calendarConnection.loading ? "Checking…" : "Calendar unavailable")
                        .foregroundStyle(.mutedInk).lineLimit(1)
                } else {
                    freeTimes(first.date)
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .frame(minHeight: 34)
        .padding(.horizontal, 16).padding(.vertical, 2)
    }

    @ViewBuilder private func freeTimes(_ first: Date) -> some View {
        let range = model.openTime(starting: first, days: days.count, fallback: hours, gap: gap)
        let minutes = range.reduce(0) { $0 + $1.openMinutes }
        if days.count > 1 {
            Menu {
                ForEach(range) { day in
                    let label = day.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    Button(label + "    " + capacityLabel(day)) { actions.openDay(day.date) }
                }
            } label: {
                Text(Display.minutes(minutes) + " open").foregroundStyle(.brand)
            }.menuStyle(.borderlessButton).fixedSize().help("Open time by day")
        } else if let day = range.first {
            if day.slots.isEmpty {
                Text(capacityLabel(day)).foregroundStyle(.mutedInk).lineLimit(1)
            } else {
                Menu {
                    Section("Available time") {
                        ForEach(day.slots, id: \.lowerBound) { slot in
                            Button("\(Display.time(slot.lowerBound))–\(Display.time(slot.upperBound))  (\(Display.minutes(slot.count)))") {
                                add(slot, day: day.date)
                            }
                        }
                    }
                    if let pauses = model.weeklyHours?.hours(on: day.date).breaks, !pauses.isEmpty {
                        Section("Protected breaks") {
                            ForEach(pauses, id: \.start) { pause in
                                Text("\(Display.time(pause.start))–\(Display.time(pause.end))    \(pause.title)")
                            }
                        }
                    }
                } label: {
                    Text(capacityLabel(day)).foregroundStyle(.brand)
                }.menuStyle(.borderlessButton).fixedSize()
                    .help("Add a task in an open slot during working hours")
            }
        }
    }

    private func capacityLabel(_ day: WorkHoursCapacity) -> String {
        if day.off { return "Day off" }
        if day.ended { return "Workday ended" }
        if day.openMinutes == 0 { return "Workday full" }
        return Display.minutes(day.openMinutes) + " open"
    }

    private func add(_ slot: Range<Int>, day: Date) {
        model.tick()
        let duration = min(slot.count, 30)
        let available = model.openTime(starting: day, days: 1, fallback: hours, gap: gap).first
        guard model.calendarConnection.ready(for: day),
              available?.slots.contains(where: { $0.contains(slot.lowerBound) && $0.upperBound >= slot.lowerBound + duration }) == true else {
            model.toast("This opening changed. Choose a new time.")
            return
        }
        actions.add(day, slot.lowerBound, duration)
    }

}

private struct PlannerLoadBar: View {
    let minutes: Int
    let capacity: Int
    let conflict: Bool
    var body: some View {
        GeometryReader { geo in
            let fraction = min(1, CGFloat(minutes) / CGFloat(max(1, capacity)))
            let tint: Color = conflict ? .coral : (minutes > capacity ? .amber : .brand)
            Capsule().fill(.line)
                .overlay(alignment: .leading) {
                    if minutes > 0 {
                        Capsule().fill(tint).frame(width: max(3, geo.size.width * fraction))
                    }
                }
        }.accessibilityHidden(true)
    }
}

private struct PlannerTrack: View {
    let day: PlannerDay
    let week: Bool
    let hours: WorkHoursDay
    let scale: CGFloat
    let now: Date
    let tints: [UUID: Color]
    let actions: PlannerActions
    @State private var target: Int?
    private let planner = Planner()
    private var minMinutes: Int { Int((26 / scale).rounded(.up)) }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                rules
                    .contentShape(Rectangle())
                    .onTapGesture(coordinateSpace: .local) { point in actions.add(day.date, snapped(point), 30) }
                    .accessibilityHidden(true)
                if hours.working && hours.issue == nil {
                    ForEach(hours.breaks, id: \.start) { pause in
                        if !week && CGFloat(pause.end - pause.start) * scale >= 20 &&
                            !day.blocks.contains(where: { $0.start < pause.end && $0.end > pause.start }) {
                            Label(pause.title, systemImage: "cup.and.saucer")
                                .font(.system(size: 12, weight: .medium)).lineLimit(1)
                                .foregroundStyle(.amber).padding(.horizontal, 11)
                                .frame(height: CGFloat(pause.end - pause.start) * scale)
                                .offset(y: CGFloat(pause.start) * scale)
                                .allowsHitTesting(false)
                                .accessibilityLabel("Protected break, " + pause.title)
                        }
                    }
                }
                // Keep the time rule behind blocks so it never strikes through their labels.
                if planner.calendar.isDate(now, inSameDayAs: day.date) {
                    let minute = planner.minute(of: now)
                    Rectangle().fill(.coral).frame(height: 1)
                        .offset(y: CGFloat(minute) * scale)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                ForEach(day.clusters(minimumMinutes: minMinutes)) { cluster in
                    render(cluster, width: geo.size.width)
                }
                if planner.calendar.isDate(now, inSameDayAs: day.date) {
                    Circle().fill(.coral).frame(width: 7, height: 7)
                        .offset(x: -2, y: CGFloat(planner.minute(of: now)) * scale - 3)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                if let target {
                    Rectangle().fill(.brand).frame(height: 2)
                        .overlay(alignment: .leading) {
                            Text(Display.time(target)).font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.paper).padding(4).background(.brand, in: RoundedRectangle(cornerRadius: 5))
                        }
                        .offset(y: CGFloat(target) * scale)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
            .plannerDrop(hover: { target = $0.map(snapped) }) { id, point in
                actions.move(id, day.date, snapped(point))
            }
        }
    }

    private func snapped(_ point: CGPoint) -> Int {
        min(1425, max(0, Int((point.y / (15 * scale)).rounded()) * 15))
    }

    private var rules: some View {
        Canvas { context, size in
            let before = hours.working ? CGFloat(hours.start) * scale : size.height
            let after = hours.working ? CGFloat(hours.end) * scale : size.height
            let quiet = GraphicsContext.Shading.color(Color.wash.opacity(0.45))
            context.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: before)), with: quiet)
            context.fill(Path(CGRect(x: 0, y: after, width: size.width, height: max(0, size.height - after))), with: quiet)
            if hours.working && hours.issue == nil {
                for pause in hours.breaks {
                    let rect = CGRect(x: 0, y: CGFloat(pause.start) * scale, width: size.width, height: CGFloat(pause.end - pause.start) * scale)
                    context.fill(Path(rect), with: .color(.amber.opacity(0.095)))
                }
            }
            context.fill(Path(CGRect(x: 0, y: 0, width: 1, height: size.height)), with: .color(.line))
            for tick in 0...48 {
                let y = CGFloat(tick * 30) * scale
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                if tick.isMultiple(of: 2) {
                    context.stroke(line, with: .color(Color.adaptive(0xDCE0EA, 0x464E61)), lineWidth: 1)
                } else if !week && !(hours.working && hours.breaks.contains(where: { $0.start < tick * 30 && $0.end > tick * 30 })) {
                    context.stroke(line, with: .color(Color.adaptive(0xE0E3EB, 0x495064).opacity(0.87)), style: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                }
            }
        }
    }

    @ViewBuilder private func render(_ cluster: PlannerCluster, width: CGFloat) -> some View {
        let column = width / CGFloat(cluster.lanes)
        if cluster.lanes > 1 && column < 74 {
            PlannerStack(cluster: cluster, actions: actions)
                .frame(width: max(1, width - 5), height: max(24, CGFloat(cluster.end - cluster.start) * scale - 3))
                .offset(x: 2, y: CGFloat(cluster.start) * scale + 1)
        } else {
            ForEach(cluster.entries) { entry in
                let block = entry.block
                let tint = block.item.projectID.flatMap { tints[$0] } ?? .brand
                let height = CGFloat(max(minMinutes, block.end - block.start)) * scale - 3
                PlannerEvent(block: block, projectColor: tint, width: max(1, column - 5), height: height, actions: actions)
                    .offset(x: column * CGFloat(entry.lane) + 2.5, y: CGFloat(block.start) * scale + 1)
            }
        }
    }
}

private struct PlannerStack: View {
    let cluster: PlannerCluster
    let actions: PlannerActions
    @State private var expanded = false

    var body: some View {
        let warning = cluster.entries.contains { $0.block.hasConflict || $0.block.isLate }
        let tint: Color = warning ? .amber : .brand
        Button { expanded.toggle() } label: {
            HStack(spacing: 4) {
                Image(systemName: warning ? "exclamationmark.triangle" : "square.stack")
                Text("\(cluster.entries.count)").monospacedDigit()
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Choose from \(cluster.entries.count) blocks at \(Display.time(cluster.start))")
        .popover(isPresented: $expanded) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(cluster.entries) { entry in
                        Button {
                            expanded = false
                            actions.position(entry.block.item)
                        } label: {
                            HStack(spacing: 8) {
                                Text(Display.time(entry.block.start)).foregroundStyle(.mutedInk).monospacedDigit()
                                if CalendarBusySpan.isBlock(entry.id) {
                                    Image(systemName: "calendar").foregroundStyle(.tide)
                                }
                                Text(entry.block.item.title).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .frame(width: 260, height: CGFloat(min(8, cluster.entries.count)) * 34)
            .padding(12)
        }
    }
}

private struct PlannerEvent: View {
    let block: PlannerBlock
    let projectColor: Color
    let width: CGFloat
    let height: CGFloat
    let actions: PlannerActions
    private var item: WorkItem { block.item }
    private var warning: Bool { block.hasConflict || block.isLate }
    private var readOnly: Bool { CalendarBusySpan.isBlock(block.id) }
    private var tint: Color { warning ? .amber : (readOnly ? .tide : (item.isDone ? .mutedInk : projectColor)) }
    private var range: String {
        (block.continuesFromYesterday ? "↳ " : "") + Display.time(block.start) + "–" + Display.time(block.end)
        + (block.continuesTomorrow ? " ↗" : "")
    }
    private var description: String {
        "\(item.title)\n\(range)" + (block.hasConflict ? "\nOverlap" : "") + (block.isLate ? "\nAfter deadline" : "")
    }

    @ViewBuilder var body: some View {
        if readOnly {
            control.help(description + "\nApple Calendar")
                .accessibilityLabel("Apple Calendar\n" + description)
                .accessibilityHint("Show calendar details")
        } else {
            control.help(description + "\nClick to schedule or drag to move")
                .accessibilityLabel(description)
                .accessibilityHint("Change the scheduled time or duration")
                .accessibilityAction(named: "Edit task") { actions.edit(item) }
                .accessibilityAction(named: item.isDone ? "Reopen" : "Complete") { actions.toggle(item) }
                .contextMenu { PlannerTaskMenu(item: item, actions: actions) }
                .plannerDrag(item)
        }
    }

    private var control: some View {
        let roomy = width >= 225
        return Button { actions.position(item) } label: {
            HStack(alignment: .top, spacing: width > 80 ? 7 : 3) {
                RoundedRectangle(cornerRadius: 2).fill(tint).frame(width: 3)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if warning || item.isDone || readOnly {
                            Image(systemName: readOnly ? "calendar" : (warning ? "exclamationmark.triangle.fill" : "checkmark"))
                                .font(.system(size: 10, weight: .medium)).foregroundStyle(tint)
                        }
                        Text(item.title).font(.system(size: width > 100 ? 13 : 11, weight: .medium))
                            .foregroundStyle(item.isDone ? Color.mutedInk : .ink)
                            .strikethrough(item.isDone)
                            .lineLimit(width >= 65 && !roomy && height >= 42 ? 2 : 1)
                        if roomy {
                            Spacer(minLength: 2)
                            Text(range).font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(.ink)
                        }
                    }
                    if height >= 55 && roomy {
                        HStack(spacing: 6) {
                            Label(Display.minutes(item.duration), systemImage: "timer").foregroundStyle(.mutedInk)
                            if readOnly && !warning { Text("Apple Calendar").foregroundStyle(.tide) }
                            if block.hasConflict { InfoTag("Overlap", color: .amber, dense: true) }
                            if block.isLate { InfoTag("After deadline", color: .coral, dense: true) }
                        }.font(.system(size: 12)).lineLimit(1)
                    } else if !roomy && width >= 52 && height >= 57 {
                        Text(width >= 106 ? range : Display.time(block.start))
                            .font(.system(size: 11).monospacedDigit()).foregroundStyle(.mutedInk)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: height >= 45 ? .topLeading : .leading)
                .padding(.vertical, height >= 45 ? 5 : 0)
            }
            .padding(.leading, 3).padding(.trailing, roomy ? 10 : 3).padding(.vertical, 3)
            .frame(width: width, height: height, alignment: .leading)
            .background(tint.opacity(item.isDone ? 0.055 : 0.105))
            .background(.paper)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PlannerMonth: View {
    @EnvironmentObject private var model: Workspace
    let date: Date
    let tints: [UUID: Color]
    let actions: PlannerActions
    private let planner = Planner()

    var body: some View {
        let dates = planner.monthGrid(containing: date)
        let days = planner.days(starting: dates.first ?? date, count: dates.count, tasks: model.planningTasks)
        GeometryReader { geo in
            let height = max(51, (geo.size.height - 36) / CGFloat(max(1, days.count / 7)))
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(dates.prefix(7), id: \.self) { date in
                        Text(date, format: .dateTime.weekday(.abbreviated))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                }
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7), spacing: 0) {
                        ForEach(days) { day in
                            PlannerMonthCell(day: day, selected: date, height: height,
                                             width: geo.size.width / 7, tints: tints, actions: actions)
                        }
                    }
                }
            }
        }
    }
}

private struct PlannerMonthCell: View {
    @EnvironmentObject private var model: Workspace
    let day: PlannerDay
    let selected: Date
    let height: CGFloat
    let width: CGFloat
    let tints: [UUID: Color]
    let actions: PlannerActions
    @State private var target = false

    var body: some View {
        let cal = Calendar.current
        let active = cal.isDate(selected, inSameDayAs: day.date)
        let today = cal.isDate(model.now, inSameDayAs: day.date)
        let inMonth = cal.isDate(selected, equalTo: day.date, toGranularity: .month)
        let count = day.blocks.count + day.flexible.count
        let firstOpen = day.blocks.first(where: { !$0.item.isDone })?.item ?? day.flexible.first
        let showName = height >= 91 && width >= 86
        let warning = day.conflictMinutes > 0 || day.blocks.contains(where: \.isLate)
        Button { actions.openDay(day.date) } label: {
            VStack(alignment: .leading, spacing: height < 64 ? 1 : 3) {
                HStack(spacing: 3) {
                    Text(day.date, format: .dateTime.day())
                        .font(.system(size: 13, weight: active || today ? .bold : .medium).monospacedDigit())
                        .foregroundStyle(today ? Color.paper : (active ? .brand : .ink))
                        .frame(width: 22, height: 22).background(today ? Color.brand : .clear, in: Circle())
                    Spacer(minLength: 0)
                    if warning {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.amber)
                    } else if !day.due.isEmpty {
                        Image(systemName: "flag.fill").font(.system(size: 10)).foregroundStyle(.coral)
                    }
                }
                if showName, let first = firstOpen ?? day.blocks.first?.item {
                    let tint = CalendarBusySpan.isBlock(first.id) ? Color.tide : first.projectID.flatMap { tints[$0] } ?? .brand
                    HStack(spacing: 4) {
                        Circle().fill(tint).frame(width: 5, height: 5)
                        Text(first.title).lineLimit(1).font(.system(size: 11, weight: .medium)).strikethrough(first.isDone)
                    }
                }
                Spacer(minLength: 0)
                if count > 0 {
                    HStack(spacing: 4) {
                        if showName && count > 1 {
                            Text("+\(count - 1) more")
                        } else if !showName || day.bookedMinutes == 0 {
                            Text(count == 1 ? "1 item" : "\(count) items")
                        }
                        if day.bookedMinutes > 0 && (width >= 120 || (showName && count == 1)) {
                            Spacer(minLength: 0)
                            Text(Display.minutes(day.bookedMinutes))
                        }
                    }.font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.mutedInk).lineLimit(1)
                    PlannerLoadBar(minutes: day.bookedMinutes, capacity: model.prefs.dailyMinutes, conflict: warning)
                        .frame(height: 3)
                }
            }
            .padding(.horizontal, width < 83 ? 6 : 10).padding(.vertical, height < 64 ? 3 : (height < 75 ? 5 : 8))
            .frame(maxWidth: .infinity).frame(height: height)
            .opacity(inMonth ? 1 : 0.54)
            .background(active || target ? Color.brand.opacity(0.08) : .clear)
            .overlay(alignment: .top) { Rectangle().fill(.line).frame(height: 1) }
            .overlay(alignment: .leading) { Rectangle().fill(.line).frame(width: 1) }
            .overlay { if target { Rectangle().strokeBorder(.brand, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
        .accessibilityValue("\(count) items, \(Display.minutes(day.bookedMinutes)) booked, \(day.due.count) due" + (warning ? ", needs review" : ""))
        .help("Open \(day.date.formatted(date: .complete, time: .omitted))\n\(count) items\n\(day.due.count) due")
        .contextMenu { Button("Add Task…") { actions.add(day.date, nil, 30) } }
        .plannerDrop(hover: { target = $0 != nil }) { id, _ in
            if let item = model.item(WorkItem.self, id: id) { actions.move(id, day.date, item.minute) }
        }
    }
}
