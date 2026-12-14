import SwiftUI
import DaymarkCore

struct RoadmapTimeline: View {
    @EnvironmentObject private var model: Workspace
    @Binding var anchor: Date?
    let rows: [RoadmapProject]
    let width: CGFloat
    let detail: Bool
    let edit: (RoadmapDraft) -> Void
    @State private var choosing = false
    @State private var first = 0
    @State private var weeks = 2

    private let pageSize = 6
    private let calendar = Calendar.current
    private var count: Int { width >= 836 ? weeks * 7 : 7 }
    private var nameWidth: CGFloat { min(210, max(138, width * 0.23)) }
    private var center: Date { calendar.startOfDay(for: anchor ?? model.now) }
    private var dates: [Date] {
        (0..<count).compactMap { calendar.date(byAdding: .day, value: $0 - (count == 7 ? 1 : 2), to: center) }
    }
    private var span: String {
        guard let start = dates.first, let end = dates.last else { return "" }
        return (start..<end).formatted(.interval.year().month(.abbreviated).day())
    }

    var body: some View {
        let start = min(first, max(0, rows.count - 1))
        let shown = rows.dropFirst(start).prefix(pageSize)
        let maxTasks = rows.lazy.map { $0.tasks.count }.max() ?? 0
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        let countWidth = min(34, ceil((String(maxTasks) as NSString).size(withAttributes: [.font: font]).width) + 1)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { choosing.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(span).font(.system(size: 16, weight: .semibold))
                        Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.mutedInk)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Jump to a date")
                .popover(isPresented: $choosing) {
                    DatePicker("Jump to a date", selection: Binding(get: { center }, set: { anchor = $0; choosing = false }),
                               displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().padding()
                }
                Spacer(minLength: 4)
                if width >= 836 {
                    Picker("Visible weeks", selection: $weeks) {
                        Text("1 week").tag(1)
                        Text("2 weeks").tag(2)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                IconButton("Previous \(count) days", "chevron.left") { shift(-count) }
                Button("Today") { anchor = nil }.help("Return to today")
                IconButton("Next \(count) days", "chevron.right") { shift(count) }
            }.padding(.bottom, 13)
            HStack(spacing: 0) {
                Text(detail ? "Task progress" : "Project")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                    .frame(width: nameWidth, alignment: .leading)
                ForEach(dates, id: \.self) { date in
                    let today = calendar.isDate(date, inSameDayAs: model.now)
                    VStack(spacing: 2) {
                        Text(date, format: .dateTime.weekday(.abbreviated)).font(.system(size: 11))
                            .foregroundStyle(today ? .brand : .mutedInk)
                        Text(date, format: .dateTime.day()).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(today ? Color.paper : .ink)
                            .frame(width: 24, height: 24)
                            .background(today ? Color.brand : .clear, in: Circle())
                    }.frame(maxWidth: .infinity).frame(height: 50)
                        .background(column(date), in: UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
                        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                }
            }
            ForEach(shown) { row in
                Divider()
                HStack(spacing: 0) {
                    if detail {
                        RoadmapProjectLabel(row: row, detail: true, countWidth: countWidth)
                            .frame(width: nameWidth, alignment: .leading)
                    } else {
                        Button { model.go(.projects, id: row.id, date: anchor) } label: {
                            RoadmapProjectLabel(row: row, detail: false, countWidth: countWidth).frame(width: nameWidth, alignment: .leading)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open \(row.project.name)")
                        .contextMenu {
                            PinToBoard(item: BoardItem(.projects, row.id))
                            Button("Add milestone…") { edit(RoadmapDraft(row)) }
                            Button("Edit project…") { model.modal = .project(row.project) }
                            if model.enabled(.tasks) {
                                Button("Open in Tasks") { model.go(.tasks, id: row.id) }
                            }
                        }
                    }
                    ForEach(dates, id: \.self) { date in
                        RoadmapCell(row: row, day: row.day(date), edit: edit)
                            .frame(maxWidth: .infinity)
                            .background(column(date))
                    }
                }
            }
            Divider()
            HStack {
                TagFlow(gap: 13) {
                    Label("Planned time", systemImage: "rectangle.fill").foregroundStyle(.mutedInk)
                    Label("Deadline", systemImage: "flag.fill").foregroundStyle(.amber)
                    Label("Milestone", systemImage: "diamond.fill").foregroundStyle(.iris)
                    Label("Done", systemImage: "checkmark").foregroundStyle(.good)
                }.font(.system(size: 11.5, weight: .medium))
                Spacer(minLength: 0)
                if rows.count > pageSize {
                    HStack(spacing: 4) {
                        IconButton("Previous projects", "chevron.left") { first = max(0, start - pageSize) }
                            .disabled(start == 0)
                        Text("\(start + 1)–\(start + shown.count) of \(rows.count)")
                            .font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                        IconButton("More projects", "chevron.right") { first = start + pageSize }
                            .disabled(start + shown.count == rows.count)
                    }.fixedSize()
                }
            }.padding(.top, 12)
        }.panel(padding: 16)
            .onChange(of: rows.map(\.id)) { first = 0 }
    }

    private func shift(_ days: Int) {
        anchor = calendar.date(byAdding: .day, value: days, to: center)
    }

    private func column(_ day: Date) -> Color {
        if calendar.isDate(day, inSameDayAs: model.now) { return Color.brand.opacity(0.075) }
        return calendar.isDateInWeekend(day) ? Color.wash.opacity(0.6) : .clear
    }
}

private struct RoadmapProjectLabel: View {
    let row: RoadmapProject
    let detail: Bool
    let countWidth: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !detail {
                HStack(spacing: 6) {
                    Image(systemName: "folder.fill").foregroundStyle(row.color).font(.caption)
                    Text(row.project.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(.mutedInk)
                }
            }
            if row.tasks.isEmpty {
                Text("No tasks").font(.caption).foregroundStyle(.mutedInk)
            } else {
                HStack(spacing: 8) {
                    RoadmapProgress(row: row)
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(String(row.completed.count)).frame(width: countWidth, alignment: .trailing)
                        Text("/")
                        Text(String(row.tasks.count)).frame(width: countWidth, alignment: .trailing)
                        Text("done").padding(.leading, 2)
                    }.font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.mutedInk)
                        .lineLimit(1).minimumScaleFactor(0.7).fixedSize(horizontal: true, vertical: false)
                }.accessibilityLabel("\(row.completed.count) of \(row.tasks.count) tasks completed")
            }
        }
        .padding(.trailing, 14)
        .accessibilityElement(children: .combine)
    }
}

private struct RoadmapCell: View {
    let row: RoadmapProject
    let day: RoadmapDay
    let edit: (RoadmapDraft) -> Void
    @State private var hovering = false
    @State private var receiving = false
    @State private var open = false
    @Environment(\.colorSchemeContrast) private var contrast

    private var label: String {
        let date = day.id.formatted(date: .complete, time: .omitted)
        let prefix = "\(row.project.name), \(date)"
        guard !day.isEmpty else { return "\(prefix). No scheduled work." }
        var lines: [String] = [prefix]
        if !day.planned.isEmpty { lines.append("\(day.planned.count) planned for \(Display.minutes(day.minutes))") }
        if !day.deadlines.isEmpty { lines.append("Due on this day – " + day.deadlines.map(\.title).joined(separator: ", ")) }
        if !day.milestones.isEmpty { lines.append("Milestones – " + day.milestones.map(\.title).joined(separator: ", ")) }
        if !day.completed.isEmpty { lines.append("\(day.completed.count) completed") }
        return lines.joined(separator: "\n")
    }
    private var marked: Bool { !day.milestones.isEmpty || !day.deadlines.isEmpty || !day.completed.isEmpty }
    private var tint: Color { day.id < row.today ? .coral : row.color }

    var body: some View {
        Group {
            if day.milestones.count == 1, let mark = day.milestones.first {
                button.draggable(token(mark)) {
                    Label(mark.title, systemImage: "diamond.fill").lineLimit(1).padding(9).background(.paper)
                }
            } else {
                button
            }
        }
        .dropDestination(for: String.self) { values, _ in
            guard values.count == 1, let value = values.first,
                  let mark = row.milestones.first(where: { token($0) == value }), mark.day != day.id else { return false }
            edit(RoadmapDraft(row, original: mark, day: day.id))
            return true
        } isTargeted: { receiving = $0 }
    }

    private func token(_ mark: RoadmapMilestone) -> String {
        "daymark.milestone/\(row.id)/\(mark.id)"
    }

    private var button: some View {
        Button { open = true } label: {
            VStack(spacing: 4) {
                if !day.planned.isEmpty {
                    Text(Display.minutes(day.minutes))
                        .font(.system(size: 12.5, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.76)
                        .foregroundStyle(tint)
                        .frame(maxWidth: .infinity).frame(height: 25)
                        .background(tint.opacity(contrast == .increased ? 0.06 : 0.14), in: RoundedRectangle(cornerRadius: 6))
                }
                if marked || !day.planned.isEmpty {
                    HStack(spacing: 3) {
                        if !day.milestones.isEmpty {
                            Image(systemName: day.milestones.allSatisfy(\.isDone) ? "diamond" : "diamond.fill").foregroundStyle(.iris)
                        }
                        if !day.deadlines.isEmpty {
                            Image(systemName: "flag.fill").foregroundStyle(day.id < row.today ? .coral : .amber)
                        }
                        if !day.completed.isEmpty {
                            Image(systemName: "checkmark").foregroundStyle(.good)
                        }
                    }.font(.system(size: 10, weight: .bold)).frame(height: 12)
                }
                if day.isEmpty && hovering { Image(systemName: "plus").foregroundStyle(.mutedInk) }
            }
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity).frame(height: 61)
            .background((hovering || receiving || open) ? Color.brand.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(receiving || open ? Color.brand : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .help(label).accessibilityLabel(label)
        .popover(isPresented: $open) {
            RoadmapDayPopover(row: row, day: day, edit: edit, close: { open = false })
        }
    }
}

struct RoadmapDayPopover: View {
    @EnvironmentObject private var model: Workspace
    let row: RoadmapProject
    let day: RoadmapDay
    let edit: (RoadmapDraft) -> Void
    let close: () -> Void

    private var grouped: [RoadmapEntry] {
        let due = Set(day.deadlines.map(\.id))
        return day.milestones.map(RoadmapEntry.milestone) + day.deadlines.map(RoadmapEntry.deadline)
            + day.planned.filter { !due.contains($0.id) }.map(RoadmapEntry.task) + day.completed.map(RoadmapEntry.task)
    }

    @State private var plan: RoadmapPlan?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(day.id, format: .dateTime.weekday(.wide).month(.abbreviated).day().year()).font(.headline)
            InfoTag(row.project.name, symbol: "folder", color: row.color)
            if let plan {
                RoadmapPlanReview(plan: plan, back: { self.plan = nil }, close: close)
            } else {
                if day.isEmpty {
                    Text("No scheduled work for this day.").foregroundStyle(.mutedInk)
                } else {
                    let reserveLink = model.enabled(.tasks) && grouped.contains(where: \.linksTask)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(grouped) { entry in
                                RoadmapEntryButton(row: row, entry: entry, showProject: false,
                                                   compact: true, reserveLink: reserveLink, edit: edit, close: close)
                            }
                        }
                    }.frame(height: min(260, CGFloat(grouped.count) * 60))
                }
                Divider()
                HStack {
                    if model.enabled(.tasks) {
                        if day.id >= row.today && !row.unscheduled.isEmpty {
                            Menu("Plan a task") {
                                Button("New task…", action: addTask)
                                Section("Unscheduled") {
                                    ForEach(row.unscheduled) { task in
                                        Button(String(task.title.prefix(80))) {
                                            do { plan = try RoadmapPlan(task, on: day.id, in: row) }
                                            catch { model.report(error) }
                                        }
                                    }
                                }
                            }.fixedSize()
                        } else {
                            Button("Add task", action: addTask)
                        }
                    }
                    Spacer()
                    Button("Add milestone") {
                        close()
                        edit(RoadmapDraft(row, day: day.id))
                    }
                }
            }
        }.padding(16).frame(width: 350)
    }

    private func addTask() {
        close()
        model.newProjectTask(row.id, day: day.id)
    }
}

struct RoadmapPlanReview: View {
    @EnvironmentObject private var model: Workspace
    let plan: RoadmapPlan
    let back: () -> Void
    let close: () -> Void
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(plan.task.title).fontWeight(.semibold).lineLimit(3).help(plan.task.title)
                Spacer()
                Text(Display.minutes(plan.task.duration)).monospacedDigit().fixedSize().foregroundStyle(.mutedInk)
            }
            HStack {
                Text("Project workload").font(.callout)
                Spacer()
                Text(Display.minutes(plan.minutesBefore)).foregroundStyle(.mutedInk)
                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                Text(Display.minutes(plan.minutesAfter)).fontWeight(.semibold)
            }.monospacedDigit().padding(10).background(.wash, in: RoundedRectangle(cornerRadius: 8))
            if let deadline = plan.task.deadline {
                let due = RoadmapDate.brief(deadline, relativeTo: model.now, inline: true)
                TagFlow {
                    InfoTag("Due \(due)", symbol: "flag", color: .mutedInk)
                    if plan.pastDeadline {
                        InfoTag("Plan after deadline", symbol: "exclamationmark.triangle", color: .coral)
                    }
                }
            }
            if let first = plan.missedMilestones.first {
                Label("After \(first.title)", systemImage: "diamond.fill")
                    .lineLimit(2).foregroundStyle(.amber).help(first.title)
                if plan.missedMilestones.count > 1 {
                    Text("After \(plan.missedMilestones.count) linked milestones in total.").font(.callout)
                }
            }
            Text("Only the planned day will change.").font(.callout).foregroundStyle(.mutedInk)
            if let errorText { Text(errorText).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Back", action: back).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Schedule", action: schedule).keyboardShortcut(.defaultAction)
                    .disabled(errorText != nil || !model.enabled(.tasks))
            }
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func schedule() {
        do {
            let receipt = try plan.apply(in: model.db)
            model.reload()
            close()
            model.toast("Task scheduled") { [weak model] in
                model?.write { try Triage(database: $0).undo(receipt) }
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}
