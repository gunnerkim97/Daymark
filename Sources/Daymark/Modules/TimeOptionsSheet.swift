import SwiftUI
import DaymarkCore

/// One opening can support hundreds of valid starts. Keep these grouped
/// until someone wants to refine the selected minute on the timeline.
struct TimeOptionsSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PlannerPreference.start) private var start = 540
    @AppStorage(PlannerPreference.end) private var end = 1020
    @AppStorage(PlannerPreference.gap) private var gap = 0
    let task: WorkItem
    let choose: (Date, Int) -> Void
    @State private var anchor: Date
    @State private var selected: Date?
    @State private var choice: Choice?
    @State private var report: (Input, TimeOptions)?
    @State private var failure: String?

    private struct Choice {
        let date: Date
        let minute: Int
    }
    private struct Input: Equatable {
        let tasks: UUID?
        let calendar: Date?
        let request: PlannerRequest
        let ready: Bool
    }
    init(task: WorkItem, now: Date, choose: @escaping (Date, Int) -> Void) {
        self.task = task
        self.choose = choose
        let today = Calendar.current.startOfDay(for: now)
        let first = max(today, min(task.day ?? today, task.deadline ?? .distantFuture, task.recurrence?.until ?? .distantFuture))
        _anchor = State(initialValue: first)
    }

    var body: some View {
        let fallback = PlannerPreference.hours(start: start, end: end)
        let availability = model.calendarConnection
        let request = PlannerRequest(day: anchor, now: model.now, days: 7,
                                     start: fallback.lowerBound, end: fallback.upperBound,
                                     gap: min(max(gap, 0), 1440), workHours: model.weeklyHours)
        let input = Input(tasks: model.stamp(WorkItem.self), calendar: availability.lastRead,
                          request: request, ready: availability.ready(for: anchor, days: 7))
        let enabled = model.enabled(.planner) && model.enabled(.tasks)
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label("Find a time", systemImage: "clock.badge.checkmark")
                    .font(.system(size: 18, weight: .semibold)).tracking(-0.25)
                Spacer()
                if let due = task.deadline {
                    InfoTag("Due \(due.formatted(.dateTime.month(.abbreviated).day()))", symbol: "flag", color: .amber)
                }
                InfoTag(Display.minutes(task.duration), symbol: "timer", color: .tide)
            }
            Text(task.title.isEmpty ? "New task" : task.title).lineLimit(1).help(task.title)
                .foregroundStyle(.mutedInk).padding(.top, -6)
            weekNavigation
            if enabled, input.ready, let (key, options) = report, key == input {
                choices(options)
            } else {
                VStack(spacing: 12) {
                    Spacer()
                    if !enabled { Text("Turn on Tasks and Planner to find an opening.") }
                    else if !input.ready {
                        Label(availability.status, systemImage: "calendar").foregroundStyle(.mutedInk)
                        if !availability.loading { Button("Check again") { availability.load(around: anchor) } }
                    } else if let failure {
                        Text(failure).foregroundStyle(.coral)
                    } else { ProgressView("Checking availability").controlSize(.small) }
                    Spacer()
                    HStack { Spacer(); cancelButton }
                }.frame(maxWidth: .infinity)
            }
        }.padding(20).frame(width: 536, height: 486).foregroundStyle(.ink).tint(.brand)
            .onChange(of: anchor, initial: true) {
                selected = nil
                choice = nil
                availability.load(around: anchor)
            }
            .task(id: input) {
                guard enabled, input.ready, input != report?.0 else { return }
                let snapshot = model.planningTasks
                let item = task
                failure = nil
                let job = Task.detached(priority: .userInitiated) {
                    try TimeOptions(task: item, tasks: snapshot, request: request)
                }
                do {
                    let value = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                    guard !Task.isCancelled else { return }
                    report = (input, value)
                } catch {
                    if !Task.isCancelled { failure = error.localizedDescription }
                }
            }
    }

    private var weekNavigation: some View {
        let today = Calendar.current.startOfDay(for: model.now)
        let planner = Planner()
        let next = planner.addingDays(7, to: anchor)
        let limit = min(task.deadline ?? .distantFuture, task.recurrence?.until ?? .distantFuture)
        return HStack(spacing: 9) {
            DatePicker("From", selection: $anchor, in: today..., displayedComponents: .date).fixedSize()
            Button("Today") { anchor = today }.disabled(anchor == today)
            Spacer()
            if gap > 0 { InfoTag("\(gap)m gap", color: .mutedInk) }
            Button { anchor = max(today, planner.addingDays(-7, to: anchor)) } label: {
                Image(systemName: "chevron.left")
            }.disabled(anchor <= today).accessibilityLabel("Previous week")
            Button { anchor = next } label: { Image(systemName: "chevron.right") }
                .disabled(next > limit).accessibilityLabel("Next week")
        }
    }

    private var cancelButton: some View {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
    }

    @ViewBuilder private func choices(_ options: TimeOptions) -> some View {
        // A refresh must never move an explicit choice to the next free day.
        let requested = choice?.date ?? selected
        if let day = options.days.first(where: { $0.id == requested }) ?? options.first ?? options.days.first {
            let picked = chosen(in: day, options: options)
            HStack(spacing: 6) {
                ForEach(options.days) { row in
                    TimeDayButton(day: row, selected: day.id == row.id) {
                        selected = row.id
                        choice = nil
                    }
                }
            }
            HStack {
                Text(day.id, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.headline)
                Spacer()
                let count = day.openings.count
                if count > 1, let (opening, _) = picked, let index = day.openings.firstIndex(of: opening) {
                    openingNavigation(day, index: index).id(day.id)
                } else if count > 0 {
                    Text(count == 1 ? "1 opening" : "\(count) openings").font(.callout).foregroundStyle(.mutedInk)
                }
            }
            if let (opening, minute) = picked {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(day.openings) { row in
                                TimeOpeningButton(opening: row, active: opening.id == row.id ? minute : nil, task: task) {
                                    choice = Choice(date: day.id, minute: row.suggested)
                                }.id(row.id)
                            }
                        }.padding(.trailing, 3)
                    }
                    .onChange(of: opening.id, initial: true) { proxy.scrollTo(opening.id) }
                }.id(day.id)
                TimeAdjustment(starts: opening.starts, duration: options.duration, minute: minute) {
                    choice = Choice(date: day.id, minute: $0)
                }
                HStack {
                    Text("Updates the draft. Save to book.").font(.callout).foregroundStyle(.mutedInk)
                    Spacer()
                    cancelButton
                    Button("Use \(Display.time(minute))") {
                        choose(day.id, minute)
                        dismiss()
                    }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .id(day.id)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "calendar.badge.exclamationmark").font(.title2).foregroundStyle(.amber)
                    Text(options.problem ?? day.unavailable).font(.callout).multilineTextAlignment(.center)
                        .lineLimit(4).help(options.problem ?? day.unavailable)
                    if day.status == .available {
                        Button("Refresh openings") { choice = nil; selected = day.id }
                    } else if let other = options.first {
                        Button("See \(other.id.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))") {
                            selected = other.id; choice = nil
                        }
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 12)
                HStack { Spacer(); cancelButton }
            }
        }
    }

    private func openingNavigation(_ day: TimeOptions.Day, index: Int) -> some View {
        let count = day.openings.count
        func move(by step: Int) {
            // Repeated shortcuts can share a handler. Read the latest choice on every press.
            let current = choice.flatMap { pick in
                day.openings.firstIndex { $0.starts.contains(pick.minute) }
            } ?? index
            let position = current + step
            guard day.openings.indices.contains(position) else { return }
            choice = Choice(date: day.id, minute: day.openings[position].suggested)
        }
        return HStack(spacing: 3) {
            IconButton("Previous opening (⌥↑)", "chevron.up") { move(by: -1) }
                .keyboardShortcut(.upArrow, modifiers: .option).disabled(index == 0)
            Text("Opening \(index + 1) of \(count)").font(.callout).foregroundStyle(.mutedInk)
                .monospacedDigit().fixedSize()
            IconButton("Next opening (⌥↓)", "chevron.down") { move(by: 1) }
                .keyboardShortcut(.downArrow, modifiers: .option).disabled(index + 1 == count)
        }
    }

    private func chosen(in day: TimeOptions.Day, options: TimeOptions) -> (TimeOptions.Opening, Int)? {
        if let choice, choice.date == day.id {
            guard let row = day.openings.first(where: { $0.starts.contains(choice.minute) }) else { return nil }
            return (row, choice.minute)
        }
        guard let preferred = options.preferred(on: day, near: task.minute) else { return nil }
        return (preferred, preferred.suggested)
    }
}

private extension TimeOptions.Day {
    var unavailable: String {
        switch status {
        case .off: return "This is a day off in your work schedule."
        case .ended: return "Working hours have ended for this day."
        case .tooShort: return "The longest opening is \(Display.minutes(longest)). Try another day or shorten the task."
        case .booked: return "Working hours are fully booked."
        case .pastDeadline: return "This day is after your deadline."
        case .pastRepeat: return "This day falls outside the repeat schedule."
        case .dependency: return "Linked tasks leave no room on this day. Check their times in task details."
        case .available: return "This start is no longer free. Choose a new opening on this day or pick a different day."
        }
    }
}

private struct TimeDayButton: View {
    @Environment(\.colorScheme) private var scheme
    let day: TimeOptions.Day
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let count = day.openings.count
        let selectedInk = scheme == .dark ? Color.black : Color.white
        let label = count > 0 ? "\(count) open" : "None"
        Button(action: action) {
            VStack(spacing: 4) {
                Text(day.id, format: .dateTime.weekday(.abbreviated)).font(.caption)
                Text(day.id, format: .dateTime.day()).font(.system(size: 17, weight: .semibold))
                Text(label).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? selectedInk : count > 0 ? Color.tide : .mutedInk)
            }.frame(maxWidth: .infinity).padding(.vertical, 7)
                .foregroundStyle(selected ? selectedInk : count > 0 ? Color.ink : .mutedInk)
                .background(selected ? Color.brand : count > 0 ? Color.tide.opacity(0.08) : .canvas,
                            in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityElement(children: .ignore)
            .accessibilityLabel("\(day.id.formatted(.dateTime.weekday(.wide).month(.wide).day())), \(count) openings")
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TimeOpeningButton: View {
    let opening: TimeOptions.Opening
    let active: Int?
    var selected: Bool { active != nil }
    let task: WorkItem
    let action: () -> Void
    var body: some View {
        let lower = opening.interval.lowerBound, upper = opening.interval.upperBound
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15)).foregroundStyle(selected ? Color.brand : .mutedInk)
                Text("\(Display.time(lower)) – \(Display.time(upper))").fontWeight(.medium).monospacedDigit()
                Text(Display.minutes(upper - lower)).foregroundStyle(.mutedInk).font(.callout)
                Spacer(minLength: 0)
                if task.minute == (active ?? opening.suggested) {
                    InfoTag("Same start", color: .iris, dense: true)
                } else if lower + task.duration == upper {
                    InfoTag("Exact fit", color: .tide, dense: true)
                }
                GeometryReader { proxy in
                    let unit = proxy.size.width / CGFloat(upper - lower)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.mutedInk.opacity(0.15))
                        Capsule().fill(selected ? Color.brand : Color.tide.opacity(0.5))
                            .frame(width: max(2, CGFloat(task.duration) * unit))
                            .offset(x: CGFloat((active ?? opening.suggested) - lower) * unit)
                    }
                }.frame(width: 92, height: 7).accessibilityHidden(true)
            }.padding(.horizontal, 12).padding(.vertical, 9)
                .background(selected ? Color.brand.opacity(0.08) : .canvas, in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct TimeAdjustment: View {
    let starts: ClosedRange<Int>
    let duration: Int
    let minute: Int
    let select: (Int) -> Void
    var body: some View {
        HStack(spacing: 10) {
            Text("Start").font(.callout).foregroundStyle(.mutedInk)
            if starts.lowerBound == starts.upperBound {
                Text("Only one start fits").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
            } else {
                Slider(value: Binding(get: { Double(minute) }, set: { select(Int($0.rounded())) }),
                       in: Double(starts.lowerBound)...Double(starts.upperBound))
                    .accessibilityLabel("Adjust start minute").accessibilityValue(Display.time(minute))
            }
            Text("\(Display.time(minute)) – \(Display.time(minute + duration))")
                .monospacedDigit().fontWeight(.semibold).fixedSize()
            Stepper("Start time", value: Binding(get: { minute }, set: select), in: starts)
                .labelsHidden().disabled(starts.lowerBound == starts.upperBound)
        }
    }
}
