import Foundation

/// App, menu bar and command-line clients share one clock. Finished breaks
/// disappear from the store, keeping work history and review totals separate.
public struct FocusService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public enum Target: Sendable {
        case work(UUID?)
        case rest
    }

    @discardableResult
    public func start(_ target: Target, minutes: Int, requireOpen: Bool = true, now: Date = Date()) throws -> FocusSession {
        try database.transaction {
            if var current = try database.all(FocusSession.self).first(where: \.active) {
                guard current.remaining(at: now) == 0 else {
                    throw DaymarkError("Finish the current timer first.")
                }
                current.finish(at: now)
                try persist(current)
            }
            let session: FocusSession
            switch target {
            case .work(let id):
                guard (1...480).contains(minutes) else { throw DaymarkError("Choose between 1 and 480 minutes.") }
                let task: WorkItem? = try id.map { id in
                    guard let row = try database.get(WorkItem.self, id: id), !requireOpen || !row.isDone else {
                        throw DaymarkError("That task is unavailable. Choose another task.")
                    }
                    return row
                }
                session = FocusSession(task: task, minutes: minutes, now: now)
            case .rest:
                guard (1...60).contains(minutes) else { throw DaymarkError("Choose a break from 1 to 60 minutes.") }
                session = FocusSession(breakMinutes: minutes, now: now)
            }
            try database.save(session)
            return try database.get(FocusSession.self, id: session.id) ?? session
        }
    }

    @discardableResult
    public func change(_ snapshot: FocusSession, _ action: (inout FocusSession) -> Void) throws -> FocusSession {
        try database.transaction {
            guard var session = try database.get(FocusSession.self, id: snapshot.id),
                  session.active, session.sameClock(as: snapshot) else {
                throw DaymarkError("The timer changed in another window. Check its current status.")
            }
            action(&session)
            guard session.id == snapshot.id, session.isBreak == snapshot.isBreak else {
                throw DaymarkError("Choose the timer again.")
            }
            try persist(session)
            return try database.get(FocusSession.self, id: session.id) ?? session
        }
    }

    private func persist(_ session: FocusSession) throws {
        if session.isBreak && !session.active {
            try database.delete(FocusSession.self, id: session.id)
        } else {
            try database.save(session)
        }
    }

    /// A note can be saved if the timer just ended while someone was typing.
    /// Conflicting notes are never overwritten, including when undoing an edit.
    @discardableResult
    public func mark(_ snapshot: FocusSession, text: String) throws -> FocusSession {
        try database.transaction {
            guard var current = try database.get(FocusSession.self, id: snapshot.id),
                  current.cue == snapshot.cue, current.startedAt == snapshot.startedAt,
                  current.taskID == snapshot.taskID else {
                throw DaymarkError("That session note changed. Reopen it to see the latest version.")
            }
            try current.setCue(text)
            try database.save(current)
            return current
        }
    }

    /// Compare the individual step so an unrelated edit to the task is preserved.
    @discardableResult
    public func toggleStep(taskID: UUID, step: Step) throws -> Step {
        try database.transaction {
            guard var task = try database.get(WorkItem.self, id: taskID), !task.isDone,
                  let index = task.steps.firstIndex(where: { $0.id == step.id }), task.steps[index] == step else {
                throw DaymarkError("This step changed. Review the latest task and try again.")
            }
            task.steps[index].isDone.toggle()
            try database.storeTask(task)
            return task.steps[index]
        }
    }
}
