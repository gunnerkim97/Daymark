#if DEBUG
import Foundation
import DaymarkCore

extension RenderFixtures {
    /// Pair the renderer's open timers with its sample tasks. The examples a
    /// person can add in Settings and the live workspace stay untouched.
    static func timeEstimates(_ model: Workspace) throws {
        guard model.isPreview, let pack = model.items(ExamplePack.self).first else { return }
        let sessions = model.items(FocusSession.self)
        let tasks = model.tasks
        let log = TimeEstimateLog(database: model.db)
        try model.db.transaction {
            for (i, id) in pack.sessions.enumerated() where !i.isMultiple(of: 4) {
                guard let original = sessions.first(where: { $0.id == id && $0.taskID == nil }),
                      var task = tasks.first(where: { $0.completedAt == original.startedAt }) else { continue }
                task.duration = [30, 40, 20, 15, 25][i % 5]
                let minutes = [20, 30, 35, 15, 25, 45, 20][i % 7]
                let finish = original.startedAt.addingTimeInterval(Double(minutes * 60))
                task.completedAt = finish
                try model.db.save(task)
                try model.db.delete(FocusSession.self, id: id)
                if i.isMultiple(of: 3) {
                    _ = try log.add(taskID: task.id, minutes: minutes, endedAt: finish)
                } else {
                    var timer = FocusSession(task: task, minutes: minutes, now: original.startedAt)
                    timer.finish(at: finish)
                    try model.db.save(timer)
                }
            }
        }
        model.reload()
    }
}
#endif
