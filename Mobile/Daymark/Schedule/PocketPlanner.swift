import SwiftUI

struct PocketPlanner: View {
    @EnvironmentObject private var store: PocketStore
    @State private var selected: Date?
    @State private var pickingDay = false
    @State private var findingTime = false
    @State private var draft: ScheduleDraft?
    private let planner = Planner()

    private var date: Date { selected ?? planner.calendar.startOfDay(for: store.now) }

    var body: some View {
        let week = planner.days(starting: planner.weekStart(containing: date), count: 7, tasks: store.tasks)
        let day = week.first { $0.date == date } ?? planner.day(date, tasks: store.tasks)
        let scheduled = Set(day.blocks.map(\.id) + day.flexible.map(\.id))
        let due = day.due.filter { !scheduled.contains($0.id) }
        let dueIDs = Set(due.map(\.id))
        let inbox = store.tasks.filter { !$0.isDone && $0.day == nil && !dueIDs.contains($0.id) }.sorted(by: Planner.order)
        let projects = Dictionary(uniqueKeysWithValues: store.projects.map { ($0.id, $0) })
        List {
            Section {
                weekStrip(week)
                DayOccupancy(day: day)
                Button { findingTime = true } label: {
                    HStack {
                        Label("Find time", systemImage: "clock.badge.checkmark")
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .accessibilityHint("Find an opening for an untimed task or an Inbox item")
                .accessibilityIdentifier("planner-find-time")
            }
            if !day.blocks.isEmpty {
                Section("Time blocks") {
                    ForEach(day.blocks) { block in
                        ScheduleTaskRow(task: block.item, project: block.item.projectID.flatMap { projects[$0] }, block: block) {
                            draft = ScheduleDraft(block.item)
                        }
                    }
                }
            }
            if !day.flexible.isEmpty {
                Section("Any time") {
                    ForEach(day.flexible) { item in
                        ScheduleTaskRow(task: item, project: item.projectID.flatMap { projects[$0] }, showDay: false) {
                            draft = ScheduleDraft(item)
                        }
                    }
                }
            }
            if scheduled.isEmpty {
                Button {
                    draft = ScheduleDraft(day: day.date)
                } label: {
                    Label("Plan a task for \(day.date.formatted(.dateTime.month(.abbreviated).day()))", systemImage: "plus.circle.fill")
                        .frame(minHeight: 38)
                }
            }
            if !due.isEmpty {
                Section("Also due this day") {
                    ForEach(due) { item in
                        ScheduleTaskRow(task: item, project: item.projectID.flatMap { projects[$0] },
                                        scheduleOn: item.day == nil ? day.date : nil) {
                            draft = ScheduleDraft(item, on: item.day == nil ? day.date : nil)
                        }
                    }
                }
            }
            if !inbox.isEmpty {
                Section {
                    ForEach(inbox) { item in
                        ScheduleTaskRow(task: item, project: item.projectID.flatMap { projects[$0] }, scheduleOn: day.date) {
                            draft = ScheduleDraft(item, on: day.date)
                        }
                    }
                } header: {
                    HStack {
                        Text("Inbox")
                        Spacer()
                        Text(inbox.count, format: .number).monospacedDigit()
                    }.accessibilityElement(children: .combine)
                } footer: {
                    Text("Tap a task to plan it for \(day.date.formatted(date: .long, time: .omitted)). Review the date and time before saving.")
                }
            }
        }
        .navigationTitle("Planner")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("Today") { selected = nil }
                Button("New task", systemImage: "plus") { draft = ScheduleDraft(day: day.date) }
            }
        }
        .sheet(item: $draft) { $0.editor }
        .sheet(isPresented: $findingTime) {
            PocketFindTime(day: day.date) { bookedDay in
                selected = bookedDay
                findingTime = false
            }
        }
        .sheet(isPresented: $pickingDay) {
            NavigationStack {
                DatePicker("Choose day", selection: Binding(get: { date }, set: {
                    selected = planner.calendar.startOfDay(for: $0)
                }), displayedComponents: .date)
                .datePickerStyle(.graphical).padding()
                .navigationTitle("Choose day").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { pickingDay = false } }
                }
            }.presentationDetents([.medium, .large])
        }
    }

    private func weekStrip(_ week: [PlannerDay]) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 0) {
                Button { pickingDay = true } label: {
                    HStack(spacing: 5) {
                        Text(date, format: .dateTime.month(.wide).year()).font(.headline)
                        Image(systemName: "chevron.down").font(.caption.weight(.bold))
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityHint("Choose a date")
                Spacer()
                ForEach([-7, 7], id: \.self) { offset in
                    Button { selected = planner.addingDays(offset, to: date) } label: {
                        Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(offset < 0 ? "Previous week" : "Next week")
                }
            }
            .padding(.leading, 8)
            HStack(spacing: 2) {
                ForEach(week) { day in
                    let active = day.date == date
                    let today = planner.calendar.isDate(day.date, inSameDayAs: store.now)
                    let count = day.blocks.count + day.flexible.count
                    Button { selected = day.date } label: {
                        VStack(spacing: 6) {
                            Text(day.date, format: .dateTime.weekday(.narrow)).font(.caption.weight(.medium))
                            Text(day.date, format: .dateTime.day()).font(.body.weight(.semibold)).monospacedDigit()
                            Circle().fill(active ? Color.white : day.conflictMinutes > 0 ? Color.orange : Color.accentColor)
                                .frame(width: 5, height: 5).opacity(count > 0 ? 1 : 0)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(active ? Color.accentColor : today ? Color.accentColor.opacity(0.1) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 11))
                        .foregroundStyle(active ? Color.white : today ? Color.accentColor : Color.primary)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
                    .accessibilityValue("\(count) planned, \(day.conflictMinutes) min overlap")
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
        .buttonStyle(.borderless).listRowInsets(EdgeInsets(top: 4, leading: 9, bottom: 12, trailing: 9))
    }
}

private struct DayOccupancy: View {
    let day: PlannerDay

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack { title.fixedSize(); Spacer(); booked.fixedSize() }
                VStack(alignment: .leading) { title; booked }
            }
            if !day.blocks.isEmpty {
                GeometryReader { geometry in
                    let unit = geometry.size.width / 1440
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.12))
                        ForEach(day.blocks) { block in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(block.hasConflict ? Color.orange : block.item.isDone ? Color.teal : Color.accentColor)
                                .frame(width: max(1, CGFloat(block.end - block.start) * unit))
                                .offset(x: CGFloat(block.start) * unit)
                        }
                    }
                    .clipped()
                }.frame(height: 10).accessibilityHidden(true)
                HStack {
                    Text("00")
                    Spacer()
                    Text("06")
                    Spacer()
                    Text("12")
                    Spacer()
                    Text("18")
                    Spacer()
                    Text("24")
                }
                .font(.caption2).monospacedDigit().foregroundStyle(.secondary).accessibilityHidden(true)
            }
            if day.conflictMinutes > 0 {
                Label("\(ScheduleStyle.duration(day.conflictMinutes)) overlap", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 6)
    }

    private var title: some View {
        Text(day.date, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.headline)
    }
    private var booked: some View {
        Text("\(ScheduleStyle.duration(day.bookedMinutes)) booked").monospacedDigit().font(.subheadline)
            .foregroundStyle(.secondary)
    }
}
