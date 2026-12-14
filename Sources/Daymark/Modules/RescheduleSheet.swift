import SwiftUI
import DaymarkCore

/// A preview stays put while the reader decides. A click on Review freezes the
/// selection. Only Apply can write, after the core recomputes the entire plan.
struct RescheduleSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PlannerPreference.start) private var savedStart = 540
    @AppStorage(PlannerPreference.end) private var savedEnd = 1020
    @AppStorage(PlannerPreference.gap) private var savedGap = 0
    @State private var source: Date
    @State private var days = 1
    @State private var initial = true
    @State private var reserve = false
    @State private var clock: Date
    @State private var skipWeekends = false
    @State private var overrides: [UUID: Bool] = [:]
    @State private var preview: Reschedule?
    @State private var reviewing = false
    @State private var problem: String?
    @State private var alert: String?
    private let applied: (WorkItem) -> Void
    private let planner = Planner()

    init(date: Date, applied: @escaping (WorkItem) -> Void) {
        let planner = Planner()
        let now = Date()
        let source = planner.calendar.startOfDay(for: date)
        let next = source > now ? 600 : min(1425, (planner.minute(of: now) / 15 + 3) * 15)
        _source = State(initialValue: source)
        _clock = State(initialValue: planner.date(on: Date(timeIntervalSince1970: 0), minute: next) ?? now)
        self.applied = applied
    }

    private var options: Reschedule.Options {
        let hours = PlannerPreference.hours(start: savedStart, end: savedEnd)
        return .init(day: planner.calendar.startOfDay(for: source), days: days,
                     resume: reserve ? planner.minute(of: clock) : nil,
                     start: hours.lowerBound, end: hours.upperBound, gap: max(0, min(1440, savedGap)),
                     skipWeekends: model.weeklyHours == nil && days > 1 && skipWeekends)
    }

    private var firstDay: Date {
        max(options.day, planner.calendar.startOfDay(for: Date()))
    }

    private var available: Bool {
        let calendar = model.calendarConnection
        return calendar.ready(for: options.day, days: 2) && calendar.ready(for: firstDay, days: days)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if reviewing {
                Text("Review new times").font(.system(size: 20, weight: .semibold))
                Text("Only the blocks below will move. All other times stay as they are.")
                    .foregroundStyle(.mutedInk)
            } else {
                header
                controls
            }
            if !available {
                EmptyPanel("Checking calendars", symbol: "calendar", message: model.calendarConnection.status)
            } else if let problem {
                EmptyPanel("Check these times", symbol: "clock", message: problem)
            } else if let preview, !preview.rows.isEmpty {
                results(preview)
            } else {
                EmptyPanel("No disrupted blocks", symbol: "calendar.badge.checkmark",
                           message: "Choose another day or set a return time to move work around an interruption.")
            }
            Divider()
            footer
        }
        .frame(width: 526, height: 456).padding(20)
        .onChange(of: options, initial: true) { old, new in
            guard !reviewing else { return }
            if old.day != new.day { overrides.removeAll() }
            if initial {
                initial = false
                let rule = model.weeklyHours?.hours(on: firstDay)
                let now = Date()
                if rule?.working == false || (firstDay <= now && planner.minute(of: now) >= (rule?.end ?? new.end)) {
                    days = 3
                }
            }
            model.calendarConnection.load(around: new.day)
            model.calendarConnection.load(around: firstDay)
            update()
        }
        .onChange(of: available) { if available && !reviewing { update() } }
        .alert("Review the schedule again", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("Refresh preview") { reload() }
        } message: { Text(alert ?? "") }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Replan time blocks").font(.system(size: 20, weight: .semibold))
            Spacer()
            InfoTag(model.weeklyHours == nil ? "\(Display.time(options.start))–\(Display.time(options.end))" : "Weekly hours",
                    symbol: "clock", color: .tide)
            if options.gap > 0 { InfoTag("\(options.gap)m gap", color: .mutedInk) }
            IconButton("Refresh preview", "arrow.clockwise", action: reload)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                DatePicker("Day to replan", selection: $source, displayedComponents: .date)
                Spacer()
                Picker("Look ahead", selection: $days) {
                    Text("1 day").tag(1)
                    Text("3 days").tag(3)
                    Text("7 days").tag(7)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 204)
            }
            HStack(spacing: 8) {
                Toggle("Resume at", isOn: $reserve)
                    .help("Leave the first day free until this time. Other days use their normal hours.")
                DatePicker("Return time", selection: $clock, displayedComponents: .hourAndMinute)
                    .labelsHidden().disabled(!reserve)
                Spacer()
                if days > 1 && model.weeklyHours == nil { Toggle("Skip weekends", isOn: $skipWeekends) }
            }
            HStack(spacing: 6) {
                Label(days == 1 ? "Openings on" : "Openings from", systemImage: "calendar")
                Text(firstDay, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .fontWeight(.semibold).foregroundStyle(.ink)
                if days > 1 {
                    Image(systemName: "arrow.right").imageScale(.small).accessibilityLabel("through")
                    Text(planner.addingDays(days - 1, to: firstDay), format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        .fontWeight(.semibold).foregroundStyle(.ink)
                }
                Spacer()
                if available && !model.calendarConnection.chosen.isEmpty {
                    InfoTag("Calendars", symbol: "checkmark", color: .good, dense: true)
                }
            }
            .font(.system(size: 12)).foregroundStyle(.mutedInk)
        }.panel(padding: 12)
    }

    private func results(_ plan: Reschedule) -> some View {
        VStack(spacing: 6) {
            if !reviewing {
                HStack(spacing: 8) {
                    Text("Affected tasks").fontWeight(.semibold)
                        .help("Uncheck a block to protect its current time. Select up to \(Reschedule.selectionLimit) at once.")
                    Text("\(plan.selectedCount) of \(plan.rows.count) selected")
                        .monospacedDigit().foregroundStyle(.mutedInk)
                    Spacer()
                    if !overrides.isEmpty {
                        Button("Suggested") { overrides.removeAll(); update() }
                    }
                    Button("Clear") {
                        overrides = Dictionary(uniqueKeysWithValues: plan.rows.map { ($0.id, false) })
                        update()
                    }.disabled(plan.selectedCount == 0)
                }
                .font(.system(size: 12)).buttonStyle(.link)
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(reviewing ? plan.rows.filter { $0.change != nil } : plan.rows) { row in
                        RescheduleCard(row: row, reviewing: reviewing,
                                       atLimit: plan.selectedCount >= Reschedule.selectionLimit) { selected in
                            overrides[row.id] = selected
                            update()
                        }
                    }
                }.padding(.vertical, 2)
            }.id(reviewing)
        }
    }

    private var footer: some View {
        HStack(spacing: 9) {
            if let preview, available, !preview.rows.isEmpty {
                let moves = preview.changes.count
                InfoTag(moves == 1 ? "1 move" : "\(moves) moves", symbol: "arrow.right",
                        color: moves == 0 ? .mutedInk : .good)
                if moves > 0 {
                    Text(Display.minutes(preview.movedMinutes)).monospacedDigit().fontWeight(.medium)
                }
                if preview.deferredCount > 0 {
                    InfoTag("\(preview.deferredCount) couldn’t fit", color: .amber)
                }
            }
            Spacer()
            if reviewing { Button("Back") { reviewing = false; update() } }
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            if reviewing {
                Button("Apply moves", action: commit).keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent).disabled(!available || !model.enabled(.planner))
                    .help("Move just the reviewed blocks (⌘S)")
            } else {
                Button("Review", action: review).keyboardShortcut(.defaultAction)
                    .disabled(!available || preview?.changes.isEmpty != false)
                    .help("Check the exact moves before applying them")
            }
        }
    }

    private func reload() {
        reviewing = false
        model.reload()
        model.calendarConnection.load(around: options.day)
        model.calendarConnection.load(around: firstDay)
        update()
    }

    private func update() {
        guard !reviewing, available else { return }
        problem = nil
        do {
            let now = Date()
            func make(_ request: Reschedule.Options) throws -> Reschedule {
                try Reschedule.preview(request, tasks: model.tasks, projects: model.projects,
                                       sessions: model.items(FocusSession.self), workHours: model.weeklyHours,
                                       calendarBlocks: model.calendarConnection.blocks, now: now,
                                       returnWindows: model.items(ReturnWindow.self))
            }
            var request = options
            let recommended = try make(request)
            if overrides.isEmpty {
                preview = recommended
            } else {
                let eligible = recommended.rows.filter { $0.state != .protected }
                let explicit = eligible.filter { overrides[$0.id] == true }
                let others = eligible.filter { overrides[$0.id] == nil && $0.selected }
                request.selection = (explicit + others).prefix(Reschedule.selectionLimit).map(\.id)
                preview = try make(request)
            }
        } catch {
            preview = nil
            problem = error.localizedDescription
        }
    }

    private func review() {
        guard !reviewing, available, let preview, !preview.changes.isEmpty else { return }
        reviewing = true
    }

    private func commit() {
        guard reviewing, available, model.enabled(.planner), let preview else { return }
        do {
            var request = options
            request.selection = preview.options.selection
            guard request == preview.options else { throw DaymarkError("The planning settings changed.") }
            let connection = model.calendarConnection
            try connection.check(preview.changes, allowConflicts: false)
            let receipt = try Reschedule.apply(request, digest: preview.digest, in: model.db,
                                               calendarBlocks: connection.blocks)
            reviewing = false
            model.reload()
            let changes = receipt.proposal.changes
            if let first = changes.first?.after { applied(first) }
            model.toast(changes.count == 1 ? "Moved 1 task" : "Moved \(changes.count) tasks") { [weak model] in
                guard let model else { return }
                model.write { db in
                    guard connection.ready(for: request.day, days: 2) else {
                        throw DaymarkError("Check calendar availability for the original day before restoring tasks.")
                    }
                    try receipt.undo(in: db, calendarBlocks: connection.blocks)
                }
            }
        } catch { alert = error.localizedDescription }
    }
}
