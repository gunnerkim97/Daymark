import Foundation
import CryptoKit

/// A single, intentionally saved place in a task. A bookmark has its own
/// identity so task edits, time changes and recurring copies remain independent.
public struct TaskHandoff: Record {
    public static let kind = "taskHandoff"
    public static let textLimit = 360
    public static let linkLimit = 4
    public let id: UUID
    public let taskID: UUID
    public let revision: UUID
    public let savedAt: Date
    public let nextAction: String
    public let stepID: UUID?
    public let snapshot: Snapshot
    public private(set) var links: [Link]

    public struct Snapshot: Codable, Equatable, Sendable {
        @CivilDay public var day: Date?
        @CivilDay public var deadline: Date?
        public let minute: Int?
        public let duration: Int
        public let stage: TaskProgress
        public let completed: Int
        public let total: Int

        init(_ task: WorkItem) {
            minute = task.minute
            duration = task.duration
            stage = task.progress
            completed = task.steps.filter(\.isDone).count
            total = task.steps.count
            day = task.day
            deadline = task.deadline
        }
    }

    public struct Target: Codable, Hashable, Identifiable, Sendable {
        public enum Kind: String, CaseIterable, Codable, Sendable {
            case note, question, run
            public var label: String {
                switch self {
                case .note: return "Note"
                case .question: return "Question"
                case .run: return "Agent run"
                }
            }
        }
        public let kind: Kind
        public let id: UUID
        public init(_ kind: Kind, _ id: UUID) {
            self.kind = kind
            self.id = id
        }
    }

    public struct Link: Codable, Equatable, Identifiable, Sendable {
        public var id: UUID { target.id }
        public let target: Target
        let digest: Data
    }

    public enum Change: String, Sendable {
        case taskFinished, stage, schedule, deadline, estimate, checklist, stepDone, stepMissing

        public var label: String {
            switch self {
            case .taskFinished: return "Task completed"
            case .stage: return "Stage changed"
            case .schedule: return "Rescheduled"
            case .deadline: return "Deadline changed"
            case .estimate: return "Estimate changed"
            case .checklist: return "Checklist changed"
            case .stepDone: return "Step completed"
            case .stepMissing: return "Step removed"
            }
        }
    }

    public func changes(in task: WorkItem) -> [Change] {
        guard task.id == taskID else { return [] }
        var result = [Change]()
        if task.isDone { result.append(.taskFinished) }
        else if snapshot.stage != task.progress { result.append(.stage) }
        if snapshot.day != task.day || snapshot.minute != task.minute { result.append(.schedule) }
        if snapshot.deadline != task.deadline { result.append(.deadline) }
        if snapshot.duration != task.duration { result.append(.estimate) }
        if snapshot.total != task.steps.count || snapshot.completed != task.steps.filter(\.isDone).count {
            result.append(.checklist)
        }
        if let stepID {
            if let step = task.steps.first(where: { $0.id == stepID }) {
                if step.isDone { result.append(.stepDone) }
            } else { result.append(.stepMissing) }
        }
        return result
    }

    /// A portable workspace carries the authored next action and links to
    /// portable records only. A local run reference never travels in JSON.
    var portable: TaskHandoff {
        var copy = self
        copy.links.removeAll { $0.target.kind == .run }
        return copy
    }

    public static func key(for taskID: UUID) -> UUID {
        let name = "daymark.bookmark.\(taskID.uuidString)"
        var bytes = Array(SHA256.hash(data: Data(name.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x80
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    init(_ task: WorkItem, action: String, step: UUID?, links: [Link], savedAt: Date) {
        id = Self.key(for: task.id)
        taskID = task.id
        nextAction = action
        stepID = step
        revision = UUID()
        self.savedAt = Date(timeIntervalSince1970: floor(savedAt.timeIntervalSince1970))
        snapshot = Snapshot(task)
        self.links = links
    }

    func validate() throws {
        guard id == Self.key(for: taskID),
              nextAction == nextAction.trimmingCharacters(in: .whitespacesAndNewlines),
              !nextAction.isEmpty, nextAction.count <= Self.textLimit,
              nextAction.utf8.count <= 8_192, !nextAction.contains("\0"),
              (1...1440).contains(snapshot.duration), (0...5000).contains(snapshot.total),
              (0...snapshot.total).contains(snapshot.completed),
              snapshot.minute.map({ snapshot.day != nil && (0..<1440).contains($0) }) ?? true,
              links.count <= Self.linkLimit, links.allSatisfy({ $0.digest.count == 32 }),
              Set(links.map(\.id)).count == links.count else {
            throw DaymarkError("Check the task bookmark’s next action, progress, time and attached links.")
        }
    }
}
