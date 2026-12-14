import SwiftUI
import DaymarkCore

extension TaskProgress {
    var symbol: String {
        switch self {
        case .todo: return "circle"
        case .doing: return "circle.lefthalf.filled"
        case .hold: return "pause.circle"
        }
    }
    var tint: Color {
        switch self {
        case .todo: return .mutedInk
        case .doing: return .brand
        case .hold: return .amber
        }
    }
}

enum TaskBoardLane: String, CaseIterable, Identifiable {
    case todo = "To do", doing = "In progress", hold = "On hold"
    case inbox = "Inbox", planned = "Planned", done = "Done"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .todo: return TaskProgress.todo.symbol
        case .doing: return TaskProgress.doing.symbol
        case .hold: return TaskProgress.hold.symbol
        case .inbox: return "tray"
        case .planned: return "calendar"
        case .done: return "checkmark.circle.fill"
        }
    }
    var tint: Color {
        switch self {
        case .todo: return .mutedInk
        case .doing, .planned: return .brand
        case .hold: return .amber
        case .inbox: return .iris
        case .done: return .good
        }
    }
    var action: TaskMutation {
        switch self {
        case .todo: return .progress(.todo)
        case .doing: return .progress(.doing)
        case .hold: return .progress(.hold)
        case .inbox: return .board(.inbox)
        case .planned: return .board(.planned)
        case .done: return .completed(true)
        }
    }
    var hint: String {
        switch self {
        case .todo: return "Return a task to the queue."
        case .doing: return "Move work here when you start."
        case .hold: return "Leave the task out of automatic plans."
        case .inbox: return "Remove the planned day and time."
        case .planned: return "Give untimed inbox work today’s date."
        case .done: return "Complete work and advance repeats."
        }
    }
}

struct TaskProgressMenu: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    var body: some View {
        Menu("Progress", systemImage: "rectangle.split.3x1") {
            ForEach(TaskProgress.allCases, id: \.self) { stage in
                Button(stage.label, systemImage: task.progress == stage ? "checkmark" : stage.symbol) {
                    model.changeTasks(.progress(stage), tasks: [task])
                }.disabled(task.progress == stage)
            }
        }
    }
}
