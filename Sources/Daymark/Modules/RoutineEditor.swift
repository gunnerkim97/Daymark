import SwiftUI
import DaymarkCore

private enum RoutineCadence: String, CaseIterable {
    case daily = "Daily", weekdays = "Weekdays", interval = "Interval", cron = "Cron"
}

struct RoutineEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Routine
    @State private var cadence: RoutineCadence
    @State private var minute = 540
    @State private var interval = "60"
    @State private var expression = "0 9 * * 1-5"
    @State private var error: String?
    @State private var showZones = false
    @State private var discard = false
    private let original: Routine
    let onSave: (Routine) -> Void

    init(_ routine: Routine, onSave: @escaping (Routine) -> Void) {
        self.onSave = onSave
        original = routine
        _draft = State(initialValue: routine)
        switch routine.schedule {
        case .daily(let time):
            _cadence = State(initialValue: .daily)
            _minute = State(initialValue: time)
        case .weekdays(let time):
            _cadence = State(initialValue: .weekdays)
            _minute = State(initialValue: time)
        case .interval(let minutes):
            _cadence = State(initialValue: .interval)
            _interval = State(initialValue: String(minutes))
        case .cron(let value):
            _cadence = State(initialValue: .cron)
            _expression = State(initialValue: value)
        }
    }

    private var candidate: Routine {
        var routine = draft
        switch cadence {
        case .daily: routine.schedule = .daily(minute: minute)
        case .weekdays: routine.schedule = .weekdays(minute: minute)
        case .interval: routine.schedule = .interval(minutes: Int(interval) ?? 0)
        case .cron: routine.schedule = .cron(expression)
        }
        return routine
    }

    private var time: Binding<Date> {
        Binding(get: {
            let cal = draft.calendar
            let reference = Date(timeIntervalSince1970: 1_704_153_600)
            return cal.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: reference) ?? reference
        }, set: { date in
            let cal = draft.calendar
            minute = cal.component(.hour, from: date) * 60 + cal.component(.minute, from: date)
        })
    }

    private var canSave: Bool {
        guard !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              draft.title.count <= 120, (try? candidate.next(after: model.now)) != nil else { return false }
        switch draft.action {
        case .feed, .githubStars: return !draft.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .agent:
            return model.enabled(.agents) && draft.profileID.flatMap { model.item(AgentProfile.self, id: $0) } != nil
                && !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: return true
        }
    }

    var body: some View {
        let new = model.item(Routine.self, id: draft.id) == nil
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(new ? "New routine" : "Edit routine").font(.system(size: 18, weight: .semibold))
                Spacer()
                Toggle("Run automatically", isOn: $draft.enabled).toggleStyle(.switch).controlSize(.small)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Grid(alignment: .leading, horizontalSpacing: 15, verticalSpacing: 11) {
                        GridRow {
                            Text("Action").foregroundStyle(.mutedInk)
                            Picker("Action", selection: $draft.action) {
                                ForEach(RoutineAction.allCases, id: \.self) { action in
                                    Label(action.title, systemImage: action.symbol).tag(action)
                                }
                            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                        }
                        GridRow {
                            Text("Name").foregroundStyle(.mutedInk)
                            TextField("Routine name", text: $draft.title)
                        }
                    }
                    Text(draft.action.detail).font(.system(size: 13)).foregroundStyle(.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                    inputs
                    Divider()
                    scheduling
                    if !model.enabled(.library), draft.action != .agent {
                        Text("The Library is hidden. Enable it in Settings to read the notes this routine saves.")
                            .font(.system(size: 12)).foregroundStyle(.amber)
                    }
                }.padding(.vertical, 4).padding(.horizontal, 3)
            }
            if let error {
                Text(error).font(.system(size: 13)).foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") {
                    if candidate != original { discard = true }
                    else { dismiss() }
                }.keyboardShortcut(.cancelAction)
                Button(new ? "Create routine" : "Save changes") { save() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!canSave)
            }
        }
        .frame(width: 478, height: draft.action == .agent ? 536 : 460)
        .padding(24).foregroundStyle(.ink)
        .interactiveDismissDisabled(candidate != original)
        .onChange(of: draft.action) { old, action in
            if draft.title == old.title { draft.title = action.title }
            draft.source = action == original.action ? original.source : ""
            if action == .agent { draft.enabled = false }
            if new, old == .dayPlan, action == .wrapUp, minute == 540 { minute = 1020 }
            error = nil
        }
        .confirmationDialog("Discard the changes to this routine?", isPresented: $discard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
    }

    @ViewBuilder private var inputs: some View {
        switch draft.action {
        case .feed:
            TextField("https://example.org/feed.xml", text: $draft.source).accessibilityLabel("Public feed address")
            Text("Use a public HTTPS feed without secrets. The first check saves up to 20 recent items.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk)
        case .githubStars:
            TextField("GitHub username", text: $draft.source)
            Text("Public stars only. The first check saves up to 20 recent repositories.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk)
        case .agent:
            let profiles = model.items(AgentProfile.self)
            if !model.enabled(.agents) {
                Text("Enable Agents in Settings to schedule a prompt.").foregroundStyle(.amber)
            } else if profiles.isEmpty {
                Button("Connect a model…") { dismiss(); model.go(.agents, section: .connections) }
            } else {
                Picker("Connection", selection: $draft.profileID) {
                    Text("Choose a connection").tag(nil as UUID?)
                    ForEach(profiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
                if let selected = profiles.first(where: { $0.id == draft.profileID }) {
                    TagFlow {
                        InfoTag(selected.modelLabel, symbol: "cpu", color: .iris, dense: true)
                        InfoTag(selected.destination, symbol: "arrow.up.right", color: .mutedInk, dense: true)
                    }
                }
                if model.enabled(.tasks) {
                    Picker("Context", selection: $draft.taskID) {
                        Text("Prompt only").tag(nil as UUID?)
                        if let id = draft.taskID, model.item(WorkItem.self, id: id) == nil {
                            Text("Missing task").tag(Optional(id))
                        }
                        ForEach(model.tasks) { item in Text(item.title).lineLimit(1).tag(Optional(item.id)) }
                    }
                } else if draft.taskID != nil {
                    HStack {
                        Text("A task is attached. Tasks is hidden.").foregroundStyle(.amber)
                        Button("Remove task") { draft.taskID = nil }
                    }
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text("Prompt").font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                    TextEditor(text: $draft.prompt).scrollContentBackground(.hidden).frame(height: 70)
                        .padding(7).background(.paper, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("Recurring prompt")
                }
                let destination = draft.profileID.flatMap { model.item(AgentProfile.self, id: $0)?.destination }
                Text("Each run sends the prompt and any selected task to \(destination ?? "the chosen connection"). API charges or plan limits may apply.")
                    .font(.system(size: 12)).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
        default: EmptyView()
        }
    }

    private var scheduling: some View {
        let next = Result { () throws -> Date in
            let value = candidate
            if value.enabled, original.enabled, value.schedule == original.schedule,
               value.timeZoneID == original.timeZoneID, value.action == original.action,
               value.source == original.source, value.prompt == original.prompt, value.taskID == original.taskID,
               value.profileID == original.profileID, let planned = original.nextRun {
                return planned
            }
            return try value.next(after: model.now)
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Schedule").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(draft.timeZoneID, systemImage: "globe") { showZones = true }
                    .buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12))
                    .popover(isPresented: $showZones) { RoutineZonePicker(zone: $draft.timeZoneID) }
            }
            Picker("Frequency", selection: $cadence) {
                ForEach(RoutineCadence.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
            }.pickerStyle(.segmented).labelsHidden()
            switch cadence {
            case .daily, .weekdays:
                DatePicker("Run at", selection: time, displayedComponents: .hourAndMinute)
                    .environment(\.timeZone, draft.calendar.timeZone)
            case .interval:
                HStack {
                    Text("Repeat every")
                    TextField("Minutes", text: $interval).frame(width: 62)
                    Text("minutes")
                }
            case .cron:
                TextField("0 9 * * 1-5", text: $expression).font(.system(.body, design: .monospaced))
                    .accessibilityLabel("Cron expression")
                TagFlow {
                    ForEach(["Minute", "Hour", "Day", "Month", "Weekday"], id: \.self) { value in
                        InfoTag(value, color: .mutedInk, dense: true)
                    }
                }
                Text("Use 0 or 7 for Sunday.").font(.caption).foregroundStyle(.mutedInk)
            }
            switch next {
            case .success(let date):
                HStack(spacing: 9) {
                    InfoTag(draft.enabled ? "Next run" : "Paused", symbol: draft.enabled ? "clock" : "pause.fill",
                            color: draft.enabled ? .brand : .mutedInk)
                    Text(draft.enabled ? localDate(date) : "Run manually at any time")
                        .font(.system(size: 13, weight: .medium))
                }
            case .failure(let failure):
                Text(failure.localizedDescription).font(.system(size: 13)).foregroundStyle(.coral)
            }
            Text("Daymark checks schedules while open. Missed runs are combined into one when you return.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func localDate(_ date: Date) -> String {
        // The editor previews the routine's pinned zone. The schedule list uses the Mac's zone.
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.timeZone = draft.calendar.timeZone
        return formatter.string(from: date)
    }

    private func save() {
        do {
            let service = RoutineService(database: model.db, agentsEnabled: model.enabled(.agents))
            let value = try service.save(candidate)
            model.reload()
            dismiss()
            onSave(value)
        } catch { self.error = error.localizedDescription }
    }
}

private struct RoutineZonePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var zone: String
    @State private var query = ""

    var body: some View {
        let zones = TimeZone.knownTimeZoneIdentifiers.filter { query.isEmpty || $0.localizedStandardContains(query) }
        VStack(alignment: .leading, spacing: 10) {
            TextField("Find a city or time zone", text: $query)
            Button("Use \(TimeZone.current.identifier)") { zone = TimeZone.current.identifier; dismiss() }
                .buttonStyle(.plain).foregroundStyle(.brand)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(zones, id: \.self) { name in
                        Button { zone = name; dismiss() } label: {
                            HStack {
                                Text(name)
                                Spacer()
                                if zone == name { Image(systemName: "checkmark").foregroundStyle(.brand) }
                            }.frame(height: 27).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(16).frame(width: 280, height: 320)
    }
}
