import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct CalendarIntegrationSettings: View {
    @EnvironmentObject private var model: Workspace
    private var calendar: CalendarIntegration { model.calendarConnection }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label("Apple Calendar", systemImage: "calendar").font(.headline)
                    Spacer()
                    if calendar.loading { ProgressView().controlSize(.small) }
                    if calendar.enabled {
                        Button(calendar.issue == nil ? "Refresh" : "Reconnect…") {
                            calendar.refresh(request: calendar.issue != nil)
                        }.disabled(calendar.loading)
                        Button("Disconnect") { calendar.disconnect() }
                    } else {
                        Button("Connect…") { calendar.connect() }.buttonStyle(.borderedProminent)
                            .disabled(model.isPreview)
                    }
                }
                if calendar.enabled {
                    if let error = calendar.issue {
                        Text(error).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
                        Button("Open Privacy Settings") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    } else if !calendar.choices.isEmpty {
                        Text("Planner will avoid busy times from these calendars.").foregroundStyle(.mutedInk)
                        ForEach(calendar.choices) { choice in
                            HStack(spacing: 10) {
                                Toggle(isOn: Binding(get: { calendar.chosen.contains(choice.id) },
                                                     set: { calendar.choose(choice.id, included: $0) })) {
                                    Text(choice.name).lineLimit(2).help(choice.name)
                                }
                                Spacer()
                                Text(choice.account).font(.caption).foregroundStyle(.mutedInk)
                                    .lineLimit(1).truncationMode(.middle).help(choice.account)
                            }
                        }
                    } else if !calendar.loading {
                        Text("No calendars are available. Add one in Apple Calendar, then refresh.").foregroundStyle(.mutedInk)
                    }
                    if calendar.issue == nil && !calendar.loading && !calendar.missing.isEmpty {
                        Text(calendar.status).foregroundStyle(.amber)
                        Button("Forget unavailable calendars") { calendar.removeMissing() }
                    }
                    if calendar.issue == nil && !calendar.choices.isEmpty {
                        Divider()
                        Toggle("Show event titles in Planner", isOn: Binding(get: { calendar.showTitles }, set: calendar.setTitles))
                        Toggle("Reserve busy all-day events", isOn: Binding(get: { calendar.includeAllDay }, set: calendar.setAllDay))
                        if let last = calendar.lastRead {
                            Text("Checked \(last.formatted(date: .abbreviated, time: .shortened)). Free and canceled events are skipped.")
                                .font(.caption).foregroundStyle(.mutedInk)
                        }
                    }
                }
                if !calendar.enabled {
                    Text("Let Planner find openings around meetings and appointments.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("macOS requires full access to read events. Daymark checks only selected calendars. Events stay in memory, outside the workspace and agent tools.")
                    .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
            CalendarExportPanel()
        }
    }
}

private struct CalendarExportPanel: View {
    @EnvironmentObject private var model: Workspace
    private enum Scope: String, CaseIterable {
        case today = "Today", week = "Next seven days", future = "Today and later", all = "All planned dates"
    }
    @State private var scope = Scope.future
    @State private var notes = false
    @State private var completed = false
    @State private var saving = false
    @State private var status: String?
    @State private var failed = false

    private var selected: [WorkItem] {
        let start = Calendar.current.startOfDay(for: model.now)
        let end = Planner().addingDays(7, to: start)
        return model.tasks.filter { task in
            guard let day = task.day, completed || !task.isDone else { return false }
            switch scope {
            case .today: return task.belongs(to: start)
            case .week: return day >= start && day < end
            case .future: return day >= start
            case .all: return true
            }
        }
    }

    var body: some View {
        let count = selected.count
        VStack(alignment: .leading, spacing: 12) {
            Label("Export tasks", systemImage: "square.and.arrow.up").font(.headline)
            Text("Save an iCalendar file without connecting Calendar. Tasks with a date but no start time become all-day events marked free. Importing the file creates a snapshot.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Picker("Dates", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { option in Text(option.rawValue) }
            }.fixedSize()
            Toggle("Include completed tasks", isOn: $completed)
            Toggle("Include task notes", isOn: $notes)
            HStack {
                Button("Export .ics…") { save() }.disabled(count == 0 || saving || model.isPreview)
                if saving { ProgressView().controlSize(.small) }
                Text(count == 1 ? "1 task" : "\(count) tasks").foregroundStyle(.mutedInk)
            }
            if let status { Text(status).foregroundStyle(failed ? Color.coral : .good).lineLimit(3) }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .onChange(of: notes) { status = nil }
            .onChange(of: scope) { status = nil }
            .onChange(of: completed) { status = nil }
    }

    private func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Daymark.ics"
        if let type = UTType(filenameExtension: "ics") { panel.allowedContentTypes = [type] }
        let items = selected
        let include = notes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saving = true
        status = nil
        Task {
            defer { saving = false }
            do {
                try await Task.detached(priority: .userInitiated) {
                    let data = try CalendarTaskExport.document(tasks: items, includeNotes: include)
                    try data.write(to: url, options: .atomic)
                }.value
                failed = false
                status = "Saved \(url.lastPathComponent)"
            } catch {
                failed = true
                status = error.localizedDescription
            }
        }
    }
}

struct CalendarConnectionSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Calendars and export").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            ScrollView { CalendarIntegrationSettings().padding(.trailing, 5) }
                .frame(height: 415)
        }.padding(21).frame(width: 504)
    }
}

struct CalendarEventDetails: View {
    var startMeeting: ((Date) -> Void)?
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let id: UUID

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Apple Calendar", systemImage: "calendar").font(.headline).foregroundStyle(.tide)
            if let event = model.calendarConnection.blocks.first(where: { $0.id == id }),
               let day = event.day, let minute = event.minute {
                Text(event.title).font(.system(size: 20, weight: .semibold)).lineLimit(4)
                Text(day, format: .dateTime.weekday(.wide).month(.wide).day().year())
                Text(event.duration == 1440 ? "All day" : Display.time(minute) + "–" + Display.time(minute + event.duration))
                    .monospacedDigit().fontWeight(.medium)
                Text("Planner reserves this time. To change the event, edit it in Calendar.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if let startMeeting, model.enabled(.library) {
                    Button("Start meeting note", systemImage: "person.2") { startMeeting(day); dismiss() }
                    Text("Only the date carries over.").font(.caption).foregroundStyle(.mutedInk)
                }
            } else {
                Text("This event is no longer visible.")
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 372)
    }
}
