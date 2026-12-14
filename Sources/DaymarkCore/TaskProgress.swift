import Foundation

/// Completion is always determined by completedAt. Finishing a task
/// remembers its previous stage so reopening can restore it.
public enum TaskProgress: String, Codable, CaseIterable, Sendable {
    case todo, doing, hold
    public var label: String {
        switch self {
        case .todo: return "To do"
        case .doing: return "In progress"
        case .hold: return "On hold"
        }
    }
}

extension WorkItem {
    public var progress: TaskProgress {
        get { stage ?? .todo }
        set { stage = newValue == .todo ? nil : newValue }
    }
    public var progressLabel: String { isDone ? "Done" : progress.label }
    public var progressKey: String { isDone ? "done" : progress.rawValue }
}
