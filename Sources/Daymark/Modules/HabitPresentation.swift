import SwiftUI
import DaymarkCore

extension Habit.Tint {
    var color: Color {
        switch self {
        case .teal: return .tide
        case .blue: return .brand
        case .rose: return .coral
        case .violet: return .iris
        case .orange: return .amber
        case .green: return .good
        }
    }
}

extension Habit.Symbol {
    var image: String {
        switch self {
        case .leaf: return "leaf"
        case .book: return "book"
        case .music: return "music.note"
        case .water: return "drop"
        case .walk: return "figure.walk"
        case .pencil: return "pencil"
        case .sun: return "sun.max"
        case .heart: return "heart"
        case .focus: return "timer"
        case .tasks: return "checklist"
        }
    }
}

extension HabitHistory.Day {
    var description: String {
        switch state {
        case .met: return "Goal met"
        case .partial: return "In progress"
        case .open: return "Open"
        case .missed: return "No entry"
        case .skipped: return "Skipped"
        case .rest: return "Rest day"
        case .paused: return "Paused"
        case .future: return "Coming up"
        case .earlier: return "Before start"
        case .unavailable: return "Module off"
        }
    }
    func unitLabel(_ item: Habit) -> String {
        target == 1 && item.measure == .tasks ? "task" : item.unit
    }
    func total(_ item: Habit) -> String {
        guard counted else { return description }
        let unit = item.unit.isEmpty ? "" : " " + unitLabel(item)
        return "\(amount) / \(target)" + unit
    }
}

/// Size from the same rows as the list. Rest days and paused habits have
/// a status in place of a quantity, so they never set the numeric width.
struct HabitColumns {
    private let current: CGFloat
    private let target: CGFloat
    private let size: CGFloat

    init(_ rows: [HabitHistory.Row], compact: Bool = false) {
        let days = rows.lazy.map(\.current).filter(\.counted)
        let pointSize: CGFloat = compact ? 11 : 12
        let font = NSFont.monospacedDigitSystemFont(ofSize: pointSize, weight: .regular)
        func width(_ maximum: Int?) -> CGFloat {
            min(48, ceil((String(maximum ?? 0) as NSString).size(withAttributes: [.font: font]).width) + 1)
        }
        current = width(days.map(\.amount).max())
        target = width(days.map(\.target).max())
        size = pointSize
    }

    func value(_ row: HabitHistory.Row) -> some View {
        let day = row.current
        let total = day.total(row.item)
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            if day.counted {
                Text(String(day.amount)).frame(width: current, alignment: .trailing)
                Text("/")
                Text(String(day.target)).frame(width: target, alignment: .trailing)
                if !row.item.unit.isEmpty { Text(day.unitLabel(row.item)) }
            } else {
                Text(day.description)
            }
        }.font(.system(size: size)).foregroundStyle(.mutedInk).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.82).help(total)
            .accessibilityElement(children: .ignore).accessibilityLabel(total)
    }
}

extension Workspace {
    @discardableResult
    func changeHabit(_ prior: Habit?, _ next: Habit?, notice: String) -> Bool {
        guard enabled(.habits) else { return false }
        do {
            try HabitService(database: db).replace(prior, with: next)
            reload()
            toast(notice) { [weak self] in
                self?.write { try HabitService(database: $0).replace(next, with: prior) }
            }
            return true
        } catch {
            reload()
            report(error)
            return false
        }
    }

    func logHabit(_ habit: Habit, day: Date, amount: Int, skipped: Bool = false) {
        do {
            let next = try habit.recording(day: day, amount: amount, skipped: skipped, now: now)
            guard next != habit else { return }
            changeHabit(habit, next, notice: skipped ? "Day skipped" : amount == 0 ? "Entry cleared" : "Habit updated")
        } catch { report(error) }
    }
}

/// A single projection supplies all cells in the graph. Recompute only if the
/// clock crosses midnight, a relevant record changes or a source is disabled.
struct HabitData<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    let days: Int
    @ViewBuilder let content: (HabitHistory) -> Content
    @State private var report: (Input, HabitHistory)?
    private struct Input: Equatable {
        let habits: UUID?
        let tasks: UUID?
        let focus: UUID?
        let day: Date
        let useTasks: Bool
        let useFocus: Bool
    }

    var body: some View {
        let habits = model.items(Habit.self)
        let useTasks = model.enabled(.tasks) && habits.contains(where: { $0.measure == .tasks })
        let useFocus = model.enabled(.focus) && habits.contains(where: { $0.measure == .focus })
        let input = Input(habits: model.stamp(Habit.self), tasks: useTasks ? model.stamp(WorkItem.self) : nil,
                          focus: useFocus ? model.stamp(FocusSession.self) : nil,
                          day: Calendar.current.startOfDay(for: model.now), useTasks: useTasks, useFocus: useFocus)
        Group {
            if let (key, value) = report, key.day == input.day, key.useTasks == useTasks, key.useFocus == useFocus {
                content(value).disabled(key != input)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: input) {
            guard report?.0 != input else { return }
            let date = model.now
            let tasks = useTasks ? model.tasks : nil
            let sessions = useFocus ? model.items(FocusSession.self) : nil
            let window = days
            let next = await Task.detached(priority: .userInitiated) {
                HabitHistory(habits: habits, now: date, days: window, tasks: tasks, sessions: sessions)
            }.value
            if !Task.isCancelled { report = (input, next) }
        }
    }
}

struct HabitRing: View {
    let item: Habit
    let day: HabitHistory.Day
    var size: CGFloat = 36
    var body: some View {
        let color = item.tint.color
        ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: size * 0.085)
            if day.fraction > 0 {
                Circle().trim(from: 0, to: day.fraction)
                    .stroke(color, style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: day.state == .met ? "checkmark" : item.symbol.image)
                .font(.system(size: size * 0.43, weight: .medium)).foregroundStyle(color)
        }.frame(width: size, height: size).padding(2).accessibilityHidden(true)
    }
}
