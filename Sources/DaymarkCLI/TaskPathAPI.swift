import Foundation
import DaymarkCore

extension Command {
    static var paths: [Command] {
        [Command("path show", "Inspect a task’s unfinished prerequisite stages or its longest chain by effort.", .read,
                 [Field("id", "Target task UUID.", required: true),
                  Field("view", "Choose stages, chain, or ready tasks.", options: ["stages", "chain", "ready"])] + Field.paging)]
    }
}

extension DaymarkAPI {
    func taskPath(_ p: Parameters) throws -> Object {
        let graph = TaskDependencies(try db.all(WorkItem.self))
        let path = try TaskPath(endingAt: p.id(), graph: graph)
        let view = p.string("view", "stages")
        let order = view == "chain" ? path.chain : view == "ready" ? path.ready : path.stages.flatMap { $0 }
        let chain = Set(path.chain)
        var levels = [UUID: Int]()
        for (index, stage) in path.stages.enumerated() {
            for id in stage { levels[id] = index + 1 }
        }
        var result = try p.page(order) { id -> Object in
            guard let task = graph.items[id], let stage = levels[id] else { throw DaymarkError("Task not found.") }
            return ["id": id.uuidString, "title": task.title, "stage": stage,
                    "minutes": task.duration, "ready": !graph.blocked(task), "inLongestChain": chain.contains(id),
                    "missing": task.waitsFor.filter { graph.items[$0] == nil }.map(\.uuidString),
                    "waitingOn": graph.waitingOn(task).map(\.uuidString)]
        }
        result["target"] = path.targetID.uuidString
        result["openTasks"] = path.openCount
        result["readyCount"] = path.ready.count
        result["openMinutes"] = path.totalMinutes
        result["longestMinutes"] = path.chainMinutes
        result["stages"] = path.stages.count
        result["missingCount"] = path.missing.count
        result["completeLinks"] = path.complete
        result["view"] = view
        return result
    }
}
