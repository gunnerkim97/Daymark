import SwiftUI
import DaymarkCore

extension OutcomeGoal.Target.Source {
    var symbol: String {
        switch self {
        case .value: return "number"
        case .tasks: return "checklist"
        case .focus: return "timer"
        case .habit: return "leaf"
        }
    }
    var color: Color {
        switch self {
        case .value: return .iris
        case .tasks: return .brand
        case .focus: return .tide
        case .habit: return .good
        }
    }
}

extension GoalProgress.State {
    var color: Color {
        switch self {
        case .ahead, .achieved: return .good
        case .behind: return .amber
        case .unavailable, .ended: return .coral
        case .upcoming: return .mutedInk
        }
    }
    var symbol: String {
        switch self {
        case .achieved: return "checkmark.seal"
        case .ahead: return "arrow.up.right"
        case .behind: return "clock"
        case .unavailable: return "link.badge.plus"
        case .ended: return "flag"
        case .upcoming: return "calendar"
        }
    }
}

extension GoalProgress {
    static func percentage(_ value: Double?) -> String {
        guard let value else { return "—" }
        if value >= 1 { return "100%" }
        return "\(min(99, Int((value * 100).rounded())))%"
    }
    var percent: String { Self.percentage(ratio) }
    var dayLabel: String {
        switch state {
        case .upcoming: return "Starts " + goal.start.formatted(.dateTime.month().day())
        case .ended: return "Ended " + goal.end.formatted(.dateTime.month().day())
        default:
            if daysLeft == 0 { return "Period ended" }
            if daysLeft == 1 { return "Last day" }
            return "\(daysLeft) days left"
        }
    }
}

extension Workspace {
    @discardableResult func changeGoal(_ before: OutcomeGoal?, to after: OutcomeGoal?, notice: String) -> Bool {
        guard enabled(.goals) else { return false }
        do {
            try GoalService(database: db).replace(before, with: after)
            reload()
            toast(notice) { [weak self] in
                self?.write { try GoalService(database: $0).replace(after, with: before) }
            }
            return true
        } catch {
            reload()
            report(error)
            return false
        }
    }
}

/// Data changes and the local date drive the plot. Do all aggregation off
/// the main actor, including the 366-day history of a habit-backed measure.
struct GoalData<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    @ViewBuilder let content: ([GoalProgress]) -> Content
    private struct Input: Equatable {
        let date: Date
        let versions: [UUID?]
        let sources: [Bool]
    }
    @State private var current: (Input, [GoalProgress])?

    var body: some View {
        let goals = model.items(OutcomeGoal.self)
        let measures = goals.flatMap(\.targets)
        let hasHabits = model.enabled(.habits) && measures.contains { $0.source == .habit }
        let habits = hasHabits ? model.items(Habit.self) : nil
        let linked = Set(measures.compactMap(\.habitID))
        let relevant = habits?.filter { linked.contains($0.id) } ?? []
        let hasWork = model.enabled(.tasks) && (measures.contains { $0.source == .tasks || $0.projectID != nil }
                                                  || relevant.contains { $0.measure == .tasks })
        let hasTime = model.enabled(.focus) && (measures.contains { $0.source == .focus } || relevant.contains { $0.measure == .focus })
        let hasProjects = model.enabled(.projects) && measures.contains { $0.projectID != nil }
        let input = Input(date: Calendar.current.startOfDay(for: model.now),
                          versions: [model.stamp(OutcomeGoal.self), hasWork ? model.stamp(WorkItem.self) : nil,
                                     hasTime ? model.stamp(FocusSession.self) : nil, hasHabits ? model.stamp(Habit.self) : nil,
                                     hasProjects ? model.stamp(Project.self) : nil],
                          sources: [hasHabits, hasWork, hasTime, hasProjects])
        Group {
            if let (key, values) = current, key.sources == input.sources {
                content(values).disabled(input != key)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: input) {
            guard current?.0 != input else { return }
            let work = hasWork ? model.tasks : nil
            let sessions = hasTime ? model.items(FocusSession.self) : nil
            let projects = hasProjects ? model.projects : nil
            let now = model.now
            let job = Task.detached(priority: .userInitiated) {
                var result = [GoalProgress]()
                for goal in goals {
                    if Task.isCancelled { return result }
                    result.append(GoalProgress(goal, now: now, tasks: work, sessions: sessions, projects: projects,
                                               habits: habits))
                }
                return result.sorted { lhs, rhs in
                    if lhs.goal.archived != rhs.goal.archived { return !lhs.goal.archived }
                    if (lhs.state == .achieved) != (rhs.state == .achieved) { return rhs.state == .achieved }
                    if lhs.goal.end != rhs.goal.end { return lhs.goal.end < rhs.goal.end }
                    return lhs.goal.title.localizedStandardCompare(rhs.goal.title) == .orderedAscending
                }
            }
            let result = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { current = (input, result) }
        }
    }
}

struct GoalGauge: View {
    let progress: GoalProgress
    let size: CGFloat
    var body: some View {
        let count = max(progress.readings.count, 1)
        let sweep = 1 / Double(count)
        let gap = count == 1 ? 0.001 : (size < 60 ? 0.027 : 0.019)
        let width = size * 0.09
        return ZStack {
            ForEach(Array(progress.readings.enumerated()), id: \.element.id) { offset, reading in
                let color = reading.issue != nil ? Color.mutedInk : reading.target.source.color
                let start = Double(offset) * sweep + gap / 2
                let fraction = reading.issue == nil ? reading.fraction : 0
                Circle().trim(from: start, to: start + sweep - gap)
                    .stroke(color.opacity(0.14), style: StrokeStyle(lineWidth: width, lineCap: .butt)).rotationEffect(.degrees(-90))
                if fraction > 0 {
                    Circle().trim(from: start, to: start + (sweep - gap) * fraction)
                        .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .butt)).rotationEffect(.degrees(-90))
                }
            }
            if progress.state == .achieved {
                Image(systemName: "checkmark").font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.good)
            } else {
                Text(progress.percent).font(.system(size: size * 0.235, weight: .bold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            }
        }.frame(width: size, height: size).padding(size * 0.05)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(progress.ratio == nil ? "Progress unavailable" : progress.percent + " of goal")
    }
}
