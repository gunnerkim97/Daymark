#if DEBUG
import Foundation

enum PocketShortlistChecks {
    static func run(root: URL, passed: (String) -> Void) throws {
        let database = try Database(url: root.appendingPathComponent("Shortlist.sqlite"))
        let peer = try Database(url: database.url)
        var parent = WorkItem(title: "Check print run")
        parent.completedAt = Date()
        try database.storeTask(parent)
        var cover = WorkItem(title: "표지 검토")
        cover.priority = 3
        cover.waitsFor = [parent.id]
        let caption = WorkItem(title: "Caption proofs")
        let otherCover = WorkItem(title: cover.title)
        let map = WorkItem(title: "Review map")
        let tasks = [cover, caption, otherCover, map]
        for item in tasks { try database.storeTask(item) }

        func require(_ condition: Bool, _ reason: String) throws {
            guard condition else { throw DaymarkError("Shortlist check failed for \(reason)") }
        }
        func reject(_ reason: String, action: () throws -> WorkItem) throws {
            do { _ = try action() }
            catch is DaymarkError { return }
            throw DaymarkError("Shortlist accepted \(reason)")
        }

        let records = try database.all(WorkItem.self)
        let graph = TaskDependencies(records)
        let candidates = tasks.compactMap { graph.items[$0.id] }
        let visible = Set(candidates.map(\.id))
        var round = try PocketShortlistRound(tasks: candidates, target: 2)
        try require(round.current(in: graph, visible: visible), "pool of ready tasks")
        round.plan.skip()
        try require(round.plan.skippedCount == 1 && round.plan.comparisonCount == 0, "unranked skip")
        round.plan.undo()
        try round.plan.prefer(cover.id, over: otherCover.id)
        try round.plan.prefer(cover.id, over: map.id)
        try round.plan.prefer(caption.id, over: otherCover.id)
        try require(round.plan.guaranteed == [cover.id] && !round.plan.isSettled, "one confirmed place")
        try reject("unfinished group") { try round.verifiedTask(cover.id, in: database, visible: visible) }
        try round.plan.prefer(caption.id, over: map.id)
        try require(round.plan.isSettled && round.plan.guaranteed == [cover.id, caption.id], "two confirmed places")
        try reject("excluded task with the same title") { try round.verifiedTask(otherCover.id, in: database, visible: visible) }
        let exact = try round.verifiedTask(cover.id, in: database, visible: visible)
        try require(exact.id == cover.id && exact.priority == 3, "identity and priority")
        try require(try peer.all(WorkItem.self) == records, "read-only comparisons")
        passed("Shortlist compares two at a time and opens the confirmed ID without changing tasks")

        try reject("filtered-out participant") {
            try round.verifiedTask(cover.id, in: database, visible: visible.subtracting([map.id]))
        }
        try peer.setCompleted(parent.id, done: false)
        let current = TaskDependencies(try database.all(WorkItem.self))
        try require(!round.current(in: current, visible: visible), "reopened prerequisite")
        try reject("changed prerequisite") { try round.verifiedTask(caption.id, in: database, visible: visible) }
        try peer.setCompleted(parent.id, done: true)
        try peer.setCompleted(map.id, done: true)
        try reject("completed participant") { try round.verifiedTask(cover.id, in: database, visible: nil) }
        passed("Shortlist refuses stale results after filter changes, reopened prerequisites and remote completion")
    }
}
#endif
