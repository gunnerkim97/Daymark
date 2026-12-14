import Foundation

/// All changes are compare-and-save operations. Reviewing a personal reminder
/// never requires enabling Memory or consulting an embedding provider.
public struct BeforeService: Sendable {
    let database: Database
    public init(database: Database) { self.database = database }

    var changed: DaymarkError { DaymarkError("The check, task or project changed. Review it again.") }
    var blocked: DaymarkError {
        DaymarkError("Choose a current confirmed method or failed attempt for an eligible task in the same project.")
    }

    public struct Preview: Sendable {
        public let topic: BeforeTopic
        public let validUntil: Date?
        let earlier: BeforeRule?
        let stamps: [String: MemoryStamp]
        let authorization: BeforeAuthorization
    }
    public struct Receipt: Sendable {
        let original: BeforeRule?
        let saved: BeforeRule
        let sequence: Int64
        let task: UUID?
        let taskVersion: Int64?
    }
    public struct Counts: Codable, Sendable, Equatable {
        public let rules: Int
        public let openTasks: Int
        public let checksDue: Int
        public let tasksToday: Int
    }

    /// Disabled, disputed and inaccessible sources contribute no matches.
    /// A local check stays useful even when a linked source is unavailable.
    public func board(for id: UUID? = nil, moment: BeforeMoment? = nil,
                      now: Date = Date(), calendar: Calendar = .current) throws -> BeforeBoard {
        for _ in 0..<2 {
            let input = try snapshot(for: id, moment: moment, now: now, calendar: calendar)
            let filtered = id == nil ? input.linked : input.linked.filter { rule in
                input.targets.contains { $0.rules.contains(rule.id) }
            }
            let links = (try? resolve(filtered, targets: linkedTargets(filtered, input: input))) ?? .none
            let board = input.board(links, now: now, calendar: calendar)
            guard database.version == input.version,
                  links.validUntil.map({ $0 > Date() }) ?? true else { continue }
            return board
        }
        throw changed
    }

    private func linkedTargets(_ links: [BeforeRule], input: BeforeSnapshot) -> [UUID: WorkItem] {
        let linked = Set(links.map(\.id))
        guard !linked.isEmpty else { return [:] }
        let tasks = input.targets.filter { !linked.isDisjoint(with: $0.rules) }
        return Dictionary(uniqueKeysWithValues: tasks.map { ($0.task.id, $0.task) })
    }

    public func preview(task: WorkItem, condition: BeforeCondition, moment: BeforeMoment,
                        instruction: BeforeInstruction, replacing: BeforeRule? = nil,
                        now: Date = Date(), calendar: Calendar = .current) throws -> Preview {
        guard let instruction = instruction.validated else {
            throw DaymarkError("Write one short line of up to 240 characters. Leave out credentials and control characters.")
        }
        guard !task.isDone, condition.matches(task), replacing?.retired != true,
              replacing == nil || replacing?.projectID == task.projectID else { throw changed }
        if let replacing, try database.get(BeforeRule.self, id: replacing.id) != replacing { throw changed }
        let draft = BeforeRule(id: replacing?.id ?? UUID(), revision: UUID(),
                               created: replacing?.created ?? MemoryKey.second(now), moment: moment,
                               projectID: task.projectID, condition: condition, instruction: instruction,
                               retired: false, shareCounts: false, marks: [])
        let input = try snapshot(for: nil, moment: nil, trial: draft, now: now, calendar: calendar)
        if let issue = input.problems[draft.id] { throw DaymarkError(issue) }
        let memory = try resolve(input.linked, targets: linkedTargets(input.linked, input: input))
        guard database.version == input.version else { throw changed }
        let board = input.board(memory, now: now, calendar: calendar)
        guard let topic = board.topics.first, topic.active else { throw blocked }
        guard topic.matches.contains(where: { $0.task == task }) else {
            if draft.fromMemory && !memory.allowed.contains(task.id) { throw blocked }
            throw changed
        }
        return Preview(topic: topic, validUntil: memory.validUntil, earlier: replacing,
                       stamps: input.stamps, authorization: memory)
    }

    @discardableResult
    public func save(_ review: Preview) throws -> Receipt {
        try database.transaction {
            let rule = review.topic.rule
            guard try database.memoryCounts(Self.inputKinds) == review.stamps,
                  try database.get(BeforeRule.self, id: rule.id) == review.earlier else { throw changed }
            try requireEnabled(rule)
            try review.authorization.validate(database)
            try requireDistinct(rule)
            return try write(rule, original: review.earlier)
        }
    }

    @discardableResult
    public func choose(_ decision: BeforeDecision?, for row: BeforeMatch, now: Date = Date(),
                       calendar: Calendar = .current) throws -> Receipt {
        let current = row.rule
        let target = row.task
        let memory = try resolve([current], targets: [target.id: target])
        if current.fromMemory {
            guard memory.allowed.contains(target.id), let live = memory.passage(for: current), live == row.passage else { throw blocked }
        }
        return try database.transaction {
            let rule = try requireCurrent(current)
            try requireEnabled(rule)
            try memory.validate(database)
            guard rule.matches(target), try database.proposalSequence(WorkItem.self, id: target.id) == row.sequence,
                  try database.get(WorkItem.self, id: target.id) == target,
                  try projectName(rule.projectID) == row.projectName else { throw changed }
            let existing = rule.marks.first { $0.taskID == target.id }
            let needsAttempt = decision == .skipped || existing?.decision == .skipped
            let stamp = try needsAttempt ? attemptsByTask([target.id], moment: rule.moment)[target.id] : nil
            let live = existing?.current(row.sequence, attempts: stamp, now: now, calendar: calendar) == true
            guard row.decision == (live ? existing?.decision : nil), decision != row.decision else { throw changed }
            var updated = rule
            updated.revision = UUID()
            updated.marks.removeAll { $0.taskID == target.id }
            if let decision {
                updated.marks.append(BeforeMark(taskID: target.id, sequence: row.sequence, decision: decision,
                                                when: MemoryKey.second(now), attempts: decision == .skipped ? stamp : nil))
            }
            return try write(updated, original: rule, target: row)
        }
    }

    /// Retiring everywhere is separate from dismissing a single occurrence.
    /// Restoring a check never restores a past tool grant.
    @discardableResult
    public func setRetired(_ value: Bool, rule: BeforeRule) throws -> Receipt {
        let memory = try value ? .none : resolve([rule], targets: [:])
        return try database.transaction {
            var current = try requireCurrent(rule)
            guard current.retired != value else { throw changed }
            if !value {
                try requireEnabled(rule)
                try requireDistinct(rule)
                try memory.validate(database)
                if rule.fromMemory, memory.passage(for: rule) == nil { throw blocked }
            }
            current.revision = UUID()
            current.retired = value
            current.shareCounts = false
            return try write(current, original: rule)
        }
    }

    public func remove(_ rule: BeforeRule) throws {
        try database.transaction {
            _ = try requireCurrent(rule)
            try database.delete(BeforeRule.self, id: rule.id)
        }
    }

    public func undo(_ receipt: Receipt) throws {
        var targets = [UUID: WorkItem]()
        if let task = receipt.task, let work = try database.get(WorkItem.self, id: task) { targets[task] = work }
        let memory = try receipt.original.map { try resolve([$0], targets: targets) } ?? .none
        try database.transaction {
            let saved = try requireCurrent(receipt.saved)
            guard try database.proposalSequence(BeforeRule.self, id: saved.id) == receipt.sequence else { throw changed }
            if let id = receipt.task,
               try database.proposalSequence(WorkItem.self, id: id) != receipt.taskVersion { throw changed }
            guard var original = receipt.original else {
                try database.delete(BeforeRule.self, id: saved.id)
                return
            }
            if !original.retired {
                try requireEnabled(original)
                try requireDistinct(original)
                try memory.validate(database)
                if original.fromMemory {
                    guard memory.passage(for: original) != nil,
                          receipt.task.map(memory.allowed.contains) ?? true else { throw blocked }
                }
            }
            // A withdrawal cannot be undone by a general undo shortcut.
            original.shareCounts = original.shareCounts && saved.shareCounts
            original.revision = UUID()
            try database.save(original)
        }
    }

    public func share(_ value: Bool, rule: BeforeRule) throws {
        try database.transaction {
            var current = try requireCurrent(rule)
            if value {
                try requireEnabled(current)
                guard !current.retired, !current.fromMemory else {
                    throw DaymarkError("Only an active personal check can share totals.")
                }
            }
            current.revision = UUID()
            current.shareCounts = value
            try database.save(current)
        }
    }

    public func sharedCounts(now: Date = Date(), calendar: Calendar = .current) throws -> Counts {
        let input = try snapshot(for: nil, moment: nil, tools: true, now: now, calendar: calendar)
        let view = input.board(.none, now: now, calendar: calendar)
        let rules = view.topics.filter(\.active).count
        guard rules > 0, database.version == input.version else {
            throw DaymarkError("No active checks are sharing totals.")
        }
        let pending = view.pending.filter { !$0.sensitive }
        return Counts(rules: rules, openTasks: pending.count,
                      checksDue: pending.reduce(0) { $0 + $1.pending.count },
                      tasksToday: pending.filter(\.today).count)
    }

    private func requireDistinct(_ rule: BeforeRule) throws {
        guard try !database.all(BeforeRule.self).contains(where: {
            $0.id != rule.id && !$0.retired && $0.condition == rule.condition
                && $0.projectID == rule.projectID && $0.moment == rule.moment && $0.instruction == rule.instruction
        }) else { throw DaymarkError("This same check already appears here.") }
    }

    private func requireEnabled(_ rule: BeforeRule) throws {
        let switches = try access()
        guard !switches.disabled.contains(rule.moment.module), !rule.fromMemory || switches.memory else { throw changed }
        try switches.requireProject(rule.projectID, database: database)
    }

    private func projectName(_ id: UUID?) throws -> String? {
        try id.flatMap { try database.get(Project.self, id: $0)?.name }
    }

    private func requireCurrent(_ rule: BeforeRule) throws -> BeforeRule {
        _ = try access()
        guard try database.get(BeforeRule.self, id: rule.id) == rule else { throw changed }
        return rule
    }

    private func write(_ rule: BeforeRule, original: BeforeRule?, target: BeforeMatch? = nil) throws -> Receipt {
        try database.save(rule)
        guard let sequence = try database.proposalSequence(BeforeRule.self, id: rule.id) else { throw changed }
        return Receipt(original: original, saved: rule, sequence: sequence, task: target?.task.id, taskVersion: target?.sequence)
    }
}
