import DaymarkCore
import Foundation

/// Both clients must have finished reading and preparing their changes
/// before either starts writing. A fresh barrier serves exactly two tasks.
private actor StartGate {
    private var waiting: CheckedContinuation<Void, Never>?

    func arrive() async {
        if let first = waiting {
            waiting = nil
            first.resume()
        } else {
            await withCheckedContinuation { waiting = $0 }
        }
    }
}

@main struct PaperRace {
    static func main() async throws {
        // Always own a private, disposable directory, even if the binary
        // is run directly with DAYMARK_DATABASE pointing somewhere else.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("race.sqlite")
        let left = PaperReturnService(database: try Database(url: path))
        let right = PaperReturnService(database: try Database(url: path))
        let time = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
        var repeating = WorkItem(title: "Reset the front desk")
        repeating.day = Calendar.current.startOfDay(for: time)
        try repeating.setRecurrence(.daily)
        try left.database.storeTask(repeating)
        try left.database.storeTask(WorkItem(title: "Refill the map rack"))
        let originals = try left.database.all(WorkItem.self)
        let selected = Set(originals.map(\.id))
        guard selected.count == 2 else { throw DaymarkError("Expected two private fixture tasks.") }

        let proof = try left.proof(day: time, stock: .letter, tasks: originals, now: time)
        let id = proof.page.id
        try left.keep(proof)
        let scan = try PaperReturnMarking.marked(proof).read()
        guard scan.count(.marked) == 1, scan.count(.uncertain) == 1 else {
            throw DaymarkError("Expected one check and one unclear stroke.")
        }

        for round in 1...32 {
            // Only these two synthetic rows are explicitly approved.
            let a = try left.plan(left.review(id), scan: scan, selected: selected, completed: time, now: time)
            let b = try right.plan(right.review(id), scan: scan, selected: selected, completed: time, now: time)
            try await race("Confirmation \(round)",
                           { try left.apply(a, approved: true, now: time) },
                           { try right.apply(b, approved: true, now: time) })

            let firstReview = try left.review(id)
            let secondReview = try right.review(id)
            let completed = try left.database.all(WorkItem.self)
            guard firstReview == secondReview, firstReview.page.batches.count == round,
                  let batch = firstReview.page.batches.last, batch.undone == nil, batch.repeats == 1,
                  firstReview.page.confirmed == selected, completed.count == 3,
                  Set(completed.filter(\.isDone).map(\.id)) == selected,
                  let next = completed.first(where: { !$0.isDone }),
                  completed.first(where: { $0.id == repeating.id })?.nextID == next.id else {
                throw DaymarkError("Confirmation \(round) produced an inconsistent group or a duplicate occurrence.")
            }

            try await race("Undo \(round)",
                           { try left.undo(batch, on: firstReview) },
                           { try right.undo(batch, on: secondReview) })
            let restored = try right.database.all(WorkItem.self)
            let page = try left.review(id).page
            guard restored.count == originals.count, restored.allSatisfy(originals.contains),
                  page.batches.count == round, page.batches.allSatisfy({ $0.undone != nil }),
                  page.confirmed.isEmpty else {
                throw DaymarkError("Undo \(round) failed to restore both original tasks.")
            }
        }
        print("32 confirmation races and 32 undo races passed on separate database connections.")
        print("Exactly one write per race. One new occurrence per confirmation. Both original tasks restored on every undo.")
    }

    private typealias Write = @Sendable () throws -> Void
    private enum Outcome: Sendable {
        case written
        case rejected(String)
    }

    private static func race(_ name: String, _ left: @escaping Write, _ right: @escaping Write) async throws {
        let gate = StartGate()
        var writes = 0
        var refusals = [String]()
        try await withThrowingTaskGroup(of: Outcome.self) { group in
            for write in [left, right] {
                group.addTask {
                    await gate.arrive()
                    do {
                        try write()
                        return .written
                    } catch let conflict as DaymarkError {
                        return .rejected(conflict.message)
                    }
                }
            }
            for try await result in group {
                switch result {
                case .written: writes += 1
                case .rejected(let reason): refusals.append(reason)
                }
            }
        }
        guard writes == 1, refusals.count == 1 else {
            throw DaymarkError("\(name) expected one write and one stale review. Got \(writes) writes.")
        }
        // An unrelated failure (e.g. a lock timeout) must not count as a
        // successful version check. Replay the old version without a race.
        do {
            try left()
        } catch let stale as DaymarkError {
            guard stale.message == refusals[0] else {
                throw DaymarkError("\(name) lost for a different reason than stale replay.")
            }
            return
        }
        throw DaymarkError("\(name) allowed a stale replay.")
    }
}
