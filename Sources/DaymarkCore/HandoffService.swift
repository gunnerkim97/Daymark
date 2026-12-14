import Foundation
import CryptoKit

/// Snapshots keep a bounded set of IDs and change fingerprints. Text, prompts
/// and model replies stay on the original records.
public struct HandoffService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public func bookmark(for taskID: UUID) throws -> TaskHandoff? {
        try database.get(TaskHandoff.self, id: TaskHandoff.key(for: taskID))
    }

    public struct Receipt: Sendable {
        public let before: TaskHandoff?
        public let after: TaskHandoff?
        fileprivate let taskExisted: Bool
    }

    @discardableResult
    public func save(task: WorkItem, replacing old: TaskHandoff?, next: String,
                     step: UUID? = nil, targets: [TaskHandoff.Target] = [],
                     preserving: Set<TaskHandoff.Target> = [], now: Date = Date()) throws -> Receipt {
        let action = next.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !action.isEmpty, action.count <= TaskHandoff.textLimit, action.utf8.count <= 8192,
              !action.contains("\0") else {
            throw DaymarkError("Write a short next action of up to \(TaskHandoff.textLimit) characters.")
        }
        guard targets.count <= TaskHandoff.linkLimit, Set(targets.map(\.id)).count == targets.count,
              preserving.isSubset(of: Set(targets)) else {
            throw DaymarkError("Choose up to four different notes, questions or agent runs.")
        }
        return try database.transaction {
            let item = try Triage(database: database).checked(task)
            guard !item.isDone else { throw DaymarkError("Reopen this task to bookmark it.") }
            guard try bookmark(for: item.id) == old else {
                throw DaymarkError("The bookmark changed. Reopen it to see the latest version.")
            }
            if let step, !item.steps.contains(where: { $0.id == step && !$0.isDone }) {
                throw DaymarkError("Choose an unfinished step, or leave the checklist selection empty.")
            }
            let links = try targets.map { target -> TaskHandoff.Link in
                if preserving.contains(target) {
                    guard let previous = old?.links.first(where: { $0.target == target }) else {
                        throw DaymarkError("Choose a link from an enabled module.")
                    }
                    return previous
                }
                guard let source = try resolve(target) else {
                    throw DaymarkError("A link is no longer available. Remove it or choose another.")
                }
                return TaskHandoff.Link(target: target, digest: source.digest)
            }
            let fresh = TaskHandoff(item, action: action, step: step, links: links, savedAt: now)
            try fresh.validate()
            try database.save(fresh)
            return Receipt(before: old, after: fresh, taskExisted: true)
        }
    }

    @discardableResult
    public func clear(_ original: TaskHandoff) throws -> Receipt {
        try database.transaction {
            _ = try Triage(database: database).checked(original)
            let exists = try database.get(WorkItem.self, id: original.taskID) != nil
            try database.delete(TaskHandoff.self, id: original.id)
            return Receipt(before: original, after: nil, taskExisted: exists)
        }
    }

    public func undo(_ receipt: Receipt) throws {
        try database.transaction {
            guard let task = receipt.after?.taskID ?? receipt.before?.taskID,
                  try bookmark(for: task) == receipt.after,
                  try !receipt.taskExisted || database.get(WorkItem.self, id: task) != nil else {
                throw DaymarkError("The task or its bookmark changed. Your newer work is safe.")
            }
            if let old = receipt.before {
                try database.save(old)
            } else if let added = receipt.after {
                try database.delete(TaskHandoff.self, id: added.id)
            }
        }
    }

    public struct Source: Sendable, Identifiable {
        public let target: TaskHandoff.Target
        public var id: UUID { target.id }
        public let title: String
        public let status: AgentStatus?
        public let worker: String?
        public let changed: Bool
        fileprivate let digest: Data
    }

    /// Encode only the focused record. The reviewed-ID collection is a Set,
    /// whose iteration order can differ between processes and launches.
    public func resolve(_ target: TaskHandoff.Target, comparedTo link: TaskHandoff.Link? = nil) throws -> Source? {
        let title: String, data: Data
        var status: AgentStatus?
        var worker: String?
        let encoder = Database.encoder()
        switch target.kind {
        case .note:
            guard let item = try database.get(Note.self, id: target.id) else { return nil }
            title = item.title
            data = try encoder.encode(item)
        case .question:
            guard var item = try database.get(ResearchQuestion.self, id: target.id) else { return nil }
            title = item.title
            let reviewed = item.reviewedIDs.map(\.uuidString).sorted()
            item.reviewedIDs.removeAll()
            data = try encoder.encode(item) + encoder.encode(reviewed)
        case .run:
            guard let item = try database.get(AgentRun.self, id: target.id) else { return nil }
            title = item.title
            status = item.status
            worker = item.teamMemberName ?? item.agent
            data = try encoder.encode(item)
        }
        let digest = Data(SHA256.hash(data: data))
        return Source(target: target, title: title, status: status, worker: worker,
                      changed: link.map { $0.digest != digest } ?? false, digest: digest)
    }
}
