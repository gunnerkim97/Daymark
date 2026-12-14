import Foundation
import DaymarkCore

/// Controlled preference replay. The designated paper rotates independently
/// of ranking. A preference should help broad questions without displacing a
/// specifically named alternative or outliving the source that authorized it.
@main struct PriorityStudy {
    struct Measure {
        var trials = 0, first = 0, present = 0, beforeFirst = 0, beforePresent = 0
        var elapsed = [Double]()
        var beforeRank = 0, afterRank = 0
        var tokens = 0, beforeTokens = 0
        mutating func add(_ trial: MemoryPriorityTrial, target: String, duration: Double) {
            trials += 1
            let old = trial.standard.firstIndex { $0.id == target }
            let new = trial.proposed.firstIndex { $0.id == target }
            if old == 0 { beforeFirst += 1 }
            if new == 0 { first += 1 }
            if old != nil { beforePresent += 1 }
            if new != nil { present += 1 }
            // One position below the last slot for a miss.
            beforeRank += (old ?? trial.standard.count) + 1
            afterRank += (new ?? trial.proposed.count) + 1
            beforeTokens += trial.standardTokens
            tokens += trial.proposedTokens
            elapsed.append(duration)
        }

        func report(_ name: String) {
            print(name, trials, "first", beforeFirst, first, "in budget", beforePresent, present,
                  "rank sum", beforeRank, afterRank, "estimated tokens", beforeTokens, tokens,
                  "median preview ms", String(format: "%.3f", elapsed.sorted()[trials / 2] * 1000))
        }
    }

    static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("Priorities.sqlite")
        let db = try Database(url: url)
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.allowTools = true
        policy.providers = [.statements, .projects]
        policy.embedding = .init(provider: .off)
        try service.configure(policy)
        var broad = Measure(), targeted = Measure()
        var exact = 0, expired = 0
        let names = ["Studio","작업실","Press","인쇄소"]
        for i in 0..<20 {
            let korean = i % 2 == 1
            let name = names[i % 4] + " \(100+i)"
            let project = Project(name: name + (korean ? " 재료" : " materials"))
            try db.save(project)
            let values = korean ? ["한지 원단", "면지 원단", "백지 원단", "판지 원단"] :
                                  ["Hemp stock", "Rice stock", "Flax stock", "Wool stock"]
            let preferred = (i / 2) % 4
            let savedAt = Date(timeIntervalSince1970: 1_771_234_567)
            var items = [MemoryEntry]()
            for value in values {
                let entry = try MemoryEntry(subject: name, predicate: "uses", object: value,
                                            category: .decision, projectID: project.id, now: savedAt)
                try service.add(entry)
                items.append(entry)
            }
            var review = try await service.tryPriorities(project: project.id, query: name)
            func selected(_ value: String) throws -> String {
                guard let id = review.rows.first(where: { $0.fact.object.name == value })?.id else {
                    throw DaymarkError("Training source was unavailable.")
                }
                return id
            }
            let target = try selected(values[preferred])
            try review.set(.prefer, for: target)
            try service.savePriorities(review)
            let lookup = MemoryService(database: try Database(url: url))
            for j in 0..<5 {
                let index = (preferred + j - 2) % 4
                let generic = korean ? ["\(name) 준비", "\(name) 진행 상황", "\(name) 재료 선택"] :
                                       ["Prepare for \(name)", "What's next at \(name)?", "Materials for \(name)"]
                let query = j < 3 ? generic[j] : values[index]
                let budget: MemoryBudget = j == 1 ? .normal : .compact
                let start = ProcessInfo.processInfo.systemUptime
                let trial = try await lookup.tryPriorities(project: project.id, query: query, budget: budget)
                let duration = ProcessInfo.processInfo.systemUptime - start
                let tools = MemoryService(database: try Database(url: url), access: .tools)
                let reply = try await tools.retrieve(.init(query, project: project.id, budget: budget, session: true))
                guard reply.context == trial.proposedContext, reply.receipt.estimatedTokens <= budget.rawValue,
                      reply.facts.allSatisfy({ $0.project == project.id }) else {
                    throw DaymarkError("A separate project client could not reproduce the preview.")
                }
                exact += 1
                if j < 3 { broad.add(trial, target: target, duration: duration) }
                else { targeted.add(trial, target: try selected(values[index]), duration: duration) }
            }
            try db.delete(MemoryEntry.self, id: items[preferred].id)
            let removed = try await lookup.tryPriorities(project: project.id, query: name)
            guard removed.stale == 1, removed.choices.isEmpty,
                  removed.standardContext == removed.proposedContext,
                  !removed.proposed.contains(where: { $0.id == target }) else {
                throw DaymarkError("An expired priority survived source removal.")
            }
            expired += 1
        }
        broad.report("Broad")
        targeted.report("Named alternative")
        print("Exact tool sessions", exact, "expired preferences", expired)
    }
}
