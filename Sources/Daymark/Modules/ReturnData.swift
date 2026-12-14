import DaymarkCore
import SwiftUI

extension ShapeStyle where Self == Color {
    static var returnInk: Color { Color.adaptive(0x2861A8, 0x95C2FF) }
}

enum ReturnText {
    static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day()) }
    static func time(_ date: Date, seconds: Bool = false) -> String {
        let calendar = Calendar.current
        let clock = Display.time(Planner(calendar: calendar).minute(of: date))
        let second = calendar.component(.second, from: date)
        return seconds && second != 0 ? clock + String(format: ":%02d", second) : clock
    }
    static func shift(_ date: Date, on first: Date) -> String {
        let n = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: first),
                                                to: Calendar.current.startOfDay(for: date)).day ?? 0
        return n > 0 ? "+\(n)" : ""
    }
    static func slot(_ date: Date, on first: Date) -> String {
        time(date, seconds: true) + shift(date, on: first)
    }
    static func elapsed(_ seconds: TimeInterval) -> String {
        let value = Int(abs(seconds))
        if value < 60 { return "\(value) s" }
        let minutes = Display.minutes(value / 60)
        return value % 60 == 0 ? minutes : "\(minutes) \(value % 60) s"
    }
}

extension ReturnWindow.Visit.Origin {
    var action: String {
        switch self {
        case .created: "New task"
        case .dated: "Keep date"
        case .inbox: "From Inbox"
        case .fixed: "Keep booking"
        }
    }
}

extension ReturnWindow.Phase {
    var label: String {
        switch self {
        case .changed: "Check visits"
        case .complete: "Return done"
        case .early: "Booked too early"
        case .late: "Check timing"
        case .next: "Scheduled"
        case .starting: "First visit"
        case .processing: "Waiting"
        case .ready: "Return window open"
        case .due: "Return due"
        }
    }
    var color: Color {
        switch self {
        case .changed, .early, .late: .amber
        case .complete, .ready, .due: .good
        case .next, .starting, .processing: .returnInk
        }
    }
}

/// A task can change independently through Planner, an approved tool or
/// another window. Resolve current titles by ID and check the actual slots.
struct ReturnRow: Identifiable, Sendable {
    let window: ReturnWindow
    let launch: WorkItem?
    let check: WorkItem?
    let phase: ReturnWindow.Phase
    let now: Date

    init(window: ReturnWindow, tasks: [UUID: WorkItem], now: Date, planner: Planner = Planner()) {
        self.window = window
        self.now = now
        launch = tasks[window.launch.id]
        check = tasks[window.check.id]
        phase = window.phase(in: tasks, now: now, planner: planner)
    }
    var id: UUID { window.id }
    var complete: Bool { phase == .complete }
    var current: Bool { phase != .changed }
    var finished: Bool { complete || window.check.end <= now }
    var title: String { check?.title ?? "Missing return task" }
    var launchTitle: String { launch?.title ?? "Missing first task" }
    var label: String {
        if phase == .late { return window.check.start > window.latest ? "Booked late" : "Window closed" }
        return phase.label
    }

    static func sorted(_ windows: [ReturnWindow], tasks: [UUID: WorkItem], now: Date, calendar: Calendar) -> [ReturnRow] {
        let planner = Planner(calendar: calendar)
        return windows.map { ReturnRow(window: $0, tasks: tasks, now: now, planner: planner) }
            .sorted { left, right in
                if left.complete != right.complete { return !left.complete }
                if left.finished != right.finished { return !left.finished }
                if left.window.check.start != right.window.check.start {
                    return left.finished ? left.window.check.start > right.window.check.start :
                        left.window.check.start < right.window.check.start
                }
                return left.id.uuidString < right.id.uuidString
            }
    }

    func conflict(in tasks: [WorkItem], planner: Planner = Planner()) -> Bool {
        guard current, !complete else { return false }
        return planner.days(starting: window.launch.start, count: 2, tasks: tasks).contains { day in
            day.blocks.contains { $0.hasConflict && window.taskIDs.contains($0.id) }
        }
    }
}

extension Workspace {
    var returnAvailable: Bool { enabled(.returnWindows) && canSuggestTasks }
    var returnRows: [ReturnRow] {
        guard returnAvailable else { return [] }
        return ReturnRow.sorted(items(ReturnWindow.self), tasks: dependencies.items, now: now, calendar: .current)
    }
    func openNextReturn() {
        guard returnAvailable else { go(.returnWindows); return }
        guard let row = returnRows.first else { go(.returnWindows, section: .returnNew); return }
        go(.returnWindows, id: row.id)
    }

    func returnContext(on date: Date, previous: ReturnWindow? = nil) -> PlannerAvailability {
        let planner = Planner()
        let starts = [date, previous?.launch.start].compactMap { $0 }
        let dates = Set(starts.flatMap { start in (-1...2).map { planner.addingDays($0, to: start) } })
        return plannerAvailability(dates)
    }

    func returnSaved(_ receipt: ReturnService.Receipt, message: String) {
        reload()
        if let window = receipt.saved { go(.returnWindows, id: window.id) }
        else { go(.returnWindows) }
        toast(message) { [weak self] in
            guard let self, self.returnAvailable, let window = receipt.saved ?? receipt.previous else { return }
            let context = self.returnContext(on: window.launch.start, previous: receipt.previous)
            do {
                try ReturnService(self.db).undo(receipt, context: context)
                self.reload()
                self.go(.returnWindows, id: receipt.previous?.id)
            } catch {
                self.reload()
                self.report(error)
            }
        }
    }
}
