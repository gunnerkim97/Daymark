import AppKit
import Combine
import EventKit
import Observation
import DaymarkCore

struct CalendarChoice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let account: String
}

private struct CalendarOptions: Codable, Equatable, Sendable {
    var enabled = false
    var chosen: Set<String> = []
    var allDay = false
    var discloseTitles = false
}

private struct CalendarSnapshot: Sendable {
    let choices: [CalendarChoice]
    let blocks: [WorkItem]
    let covered: Set<Date>
}

/// EventKit fetches are synchronous. Keep all store objects on this actor,
/// sending value snapshots to the main actor after each requested change.
private actor CalendarSource {
    private lazy var store = EKEventStore()

    func fetch(_ options: CalendarOptions, months: [Date], request: Bool) async throws -> CalendarSnapshot {
        try Task.checkCancellation()
        if request && EKEventStore.authorizationStatus(for: .event) != .fullAccess {
            _ = try await store.requestFullAccessToEvents()
        }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            throw DaymarkError("Allow full access for Daymark in System Settings › Privacy & Security › Calendars, then refresh.")
        }
        try Task.checkCancellation()
        let calendars = store.calendars(for: .event)
        let choices = calendars.map {
            CalendarChoice(id: $0.calendarIdentifier, name: $0.title, account: $0.source?.title ?? "")
        }.sorted { ($0.account, $0.name) < ($1.account, $1.name) }
        let selected = calendars.filter { options.chosen.contains($0.calendarIdentifier) }
        // An empty predicate array may imply all calendars. Never issue it.
        guard !selected.isEmpty else { return CalendarSnapshot(choices: choices, blocks: [], covered: []) }

        let cal = Calendar.current
        let planner = Planner(calendar: cal)
        var projected: [UUID: WorkItem] = [:]
        var covered: Set<Date> = []
        for date in months {
            try Task.checkCancellation()
            guard let month = cal.dateInterval(of: .month, for: date) else { continue }
            // Include the neighboring weekdays in the month grid, the last
            // possible seven-day preview and a day for overnight continuations.
            let from = planner.addingDays(-7, to: month.start)
            let to = planner.addingDays(8, to: month.end)
            let interval = DateInterval(start: from, end: to)
            let predicate = store.predicateForEvents(withStart: from, end: to, calendars: selected)
            for event in store.events(matching: predicate) {
                try Task.checkCancellation()
                guard let source = event.calendar?.calendarIdentifier, options.chosen.contains(source),
                      event.status != .canceled, event.availability != .free,
                      !event.isAllDay || options.allDay,
                      let start = event.startDate, let end = event.endDate, end > start else { continue }
                if event.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) == true { continue }
                let span = CalendarBusySpan(key: source + "|" + event.calendarItemIdentifier,
                                            title: options.discloseTitles ? event.title : nil,
                                            start: start, end: end, allDay: event.isAllDay)
                for item in span.blocks(in: interval, calendar: cal, includeAllDay: options.allDay,
                                        showTitles: options.discloseTitles) {
                    projected[item.id] = item
                }
            }
            covered.insert(month.start)
        }
        return CalendarSnapshot(choices: choices, blocks: projected.values.sorted(by: WorkItem.plannedOrder), covered: covered)
    }
}

/// Preferences are specific to this Mac. Neither the calendar list nor the
/// event snapshot goes through the database, backup, CLI, model or MCP.
@Observable @MainActor
final class CalendarIntegration {
    private static let key = "daymark.calendar.options"
    private var options = CalendarOptions()
    private(set) var choices: [CalendarChoice] = []
    private(set) var blocks: [WorkItem] = []
    private(set) var loading = false
    private(set) var issue: String?
    private(set) var lastRead: Date?
    private var covered: Set<Date> = []
    @ObservationIgnored private var months: [Date] = []
    @ObservationIgnored private var source: CalendarSource?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var listeners = Set<AnyCancellable>()
    @ObservationIgnored private let isolated = ProcessInfo.processInfo.environment["DAYMARK_PREVIEW"] != nil

    var enabled: Bool { options.enabled }
    var chosen: Set<String> { options.chosen }
    var showTitles: Bool { options.discloseTitles }
    var includeAllDay: Bool { options.allDay }
    var missing: Set<String> { options.chosen.subtracting(choices.map(\.id)) }
    var status: String {
        if loading { return "Checking calendars…" }
        if let issue { return issue }
        if !missing.isEmpty { return "A chosen calendar is unavailable. Review your selection." }
        if !enabled { return "Calendar is disconnected." }
        if chosen.isEmpty { return "Select calendars to reserve busy times." }
        return "\(chosen.count) selected"
    }

    init() {
        guard !isolated, let data = UserDefaults.standard.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(CalendarOptions.self, from: data), saved.enabled else { return }
        options = saved
        refresh()
    }

    func isBlock(_ id: UUID) -> Bool { CalendarBusySpan.isBlock(id) }

    func ready(for date: Date, days: Int = 1) -> Bool {
        guard enabled && !chosen.isEmpty else { return true }
        guard issue == nil && !loading && missing.isEmpty else { return false }
        // Include one extra day in case a task extends through midnight.
        let planner = Planner()
        let through = planner.addingDays(days + 1, to: date)
        return covered.contains { anchor in
            guard let month = Calendar.current.dateInterval(of: .month, for: anchor) else { return false }
            return date >= planner.addingDays(-7, to: month.start) && through <= planner.addingDays(8, to: month.end)
        }
    }

    func check(_ changes: [PlannerChange], allowConflicts: Bool) throws {
        let planner = Planner()
        var affected = Set<Date>()
        for change in changes {
            guard !isBlock(change.id) else { throw DaymarkError("Calendar events are read-only in Daymark.") }
            guard let day = change.after.day, let minute = change.after.minute else { continue }
            guard ready(for: day) else { throw DaymarkError(status) }
            guard !allowConflicts, !blocks.isEmpty else { continue }
            affected.insert(planner.calendar.startOfDay(for: day))
            if change.after.duration > 1440 - minute { affected.insert(planner.addingDays(1, to: day)) }
        }
        guard !affected.isEmpty else { return }
        let candidates = blocks + changes.map(\.after)
        for date in affected {
            let overlaps = planner.day(date, tasks: candidates).blocks.contains { $0.hasConflict && !isBlock($0.id) }
            if overlaps { throw DaymarkError("Your calendar changed. Check this time before applying the plan.") }
        }
    }

    func load(around date: Date) {
        guard enabled, !isolated else { return }
        let key = month(date)
        if !months.contains(key) {
            months.insert(key, at: 0)
            refresh()
        } else {
            // Promote the visible month before a sheet requests another one.
            months.removeAll { $0 == key }
            months.insert(key, at: 0)
            if !loading && !covered.contains(key) && !chosen.isEmpty && issue == nil && missing.isEmpty {
                refresh()
            }
        }
    }

    func connect() {
        guard !isolated, !loading else { return }
        options.enabled = true
        refresh(request: true)
    }

    func disconnect() {
        reader?.cancel()
        listeners.removeAll()
        source = nil
        options = CalendarOptions()
        clear()
        months = []
        issue = nil
        loading = false
        if !isolated { UserDefaults.standard.removeObject(forKey: Self.key) }
    }

    func choose(_ id: String, included: Bool) {
        if included { options.chosen.insert(id) } else { options.chosen.remove(id) }
        changed()
    }
    func removeMissing() { options.chosen.subtract(missing); changed() }
    func setTitles(_ show: Bool) { options.discloseTitles = show; changed() }
    func setAllDay(_ include: Bool) { options.allDay = include; changed() }

    private func month(_ date: Date) -> Date { Calendar.current.dateInterval(of: .month, for: date)?.start ?? date }
    private func changed() {
        blocks = []
        covered = []
        saveOptions()
        refresh()
    }
    private func clear() {
        blocks = []
        choices = []
        covered = []
        lastRead = nil
    }
    private func saveOptions() {
        guard !isolated, let data = try? JSONEncoder().encode(options) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }
    private func listen() {
        guard listeners.isEmpty else { return }
        let center = NotificationCenter.default
        Publishers.MergeMany([Notification.Name.EKEventStoreChanged, NSApplication.didBecomeActiveNotification,
                              .NSSystemTimeZoneDidChange, .NSCalendarDayChanged].map { center.publisher(for: $0) })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] notification in
                guard let self else { return }
                if notification.name == .NSSystemTimeZoneDidChange {
                    self.months = self.months.map(self.month)
                }
                self.refresh(debounce: true)
            }.store(in: &listeners)
    }

    func refresh(request: Bool = false, debounce: Bool = false) {
        guard enabled && !isolated else { return }
        guard Bundle.main.bundleURL.pathExtension == "app",
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else {
            issue = "Open the packaged Daymark app to connect Calendar."
            return
        }
        let today = month(Date())
        // Keep only the current month and two recently requested months.
        months = [today] + Array(months.filter { $0 != today }.prefix(2))
        loading = true
        issue = nil
        reader?.cancel()
        let service = source ?? CalendarSource()
        source = service
        reader = Task { [weak self, options, months] in
            do {
                if debounce { try await Task.sleep(for: .milliseconds(260)) }
                let snapshot = try await service.fetch(options, months: months, request: request)
                try Task.checkCancellation()
                guard let self else { return }
                self.choices = snapshot.choices
                self.blocks = snapshot.blocks
                self.covered = snapshot.covered
                self.lastRead = Date()
                self.saveOptions()
                self.listen()
                self.loading = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.clear()
                self.issue = error.localizedDescription
                self.loading = false
            }
        }
    }
}

extension Workspace {
    var planningTasks: [WorkItem] {
        let overlay = calendarConnection.blocks
        return overlay.isEmpty ? tasks : tasks + overlay
    }
}
