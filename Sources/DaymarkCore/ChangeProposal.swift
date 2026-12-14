import Foundation

/// These are the only operations a proposal can describe. The submitter
/// cannot provide a replacement record, change a profile or request a run.
public struct ProposalDraft: Sendable, Encodable {
    public enum Action: Sendable, Encodable {
        case createProject(String)
        case createTask(TaskDelta)
        case editTask(UUID, version: String, TaskDelta)
        case appendNote(UUID, version: String, text: String)
    }
    public struct TaskDelta: Sendable, Encodable {
        public var title: String?
        @CivilDay public var day: Date?
        public var minute: Int?
        public var duration: Int?
        @CivilDay public var deadline: Date?
        public var priority: Int?
        public var tags: [String]
        /// A project UUID or the key of a new project in this proposal.
        public var project: String?
        /// Existing task UUIDs or keys of earlier proposed tasks.
        public var after: [String]

        public init(title: String? = nil, day: Date? = nil, minute: Int? = nil, duration: Int? = nil,
                    deadline: Date? = nil, priority: Int? = nil, tags: [String] = [],
                    project: String? = nil, after: [String] = []) {
            self.title = title
            self.day = day
            self.minute = minute
            self.duration = duration
            self.deadline = deadline
            self.priority = priority
            self.tags = tags
            self.project = project
            self.after = after
        }
    }
    public struct Change: Sendable, Encodable {
        public let key: String
        public let reason: String
        public let action: Action
        public init(_ key: String, reason: String = "", _ action: Action) {
            self.key = key
            self.reason = reason
            self.action = action
        }
    }

    public let id: UUID
    public let title: String
    public let author: String
    public let reason: String
    public let changes: [Change]
    public init(id: UUID, title: String, author: String, reason: String, changes: [Change]) {
        self.id = id
        self.title = title
        self.author = author
        self.reason = reason
        self.changes = changes
    }
}

/// Snapshots contain only fields shown during review. A task's private
/// notes, checklist and other properties stay on the source record.
public struct ChangeProposal: Record {
    public static let kind = "changeProposal"
    public static let limit = 20
    public enum State: String, Codable, Sendable, CaseIterable {
        case pending, applied, declined, undone
    }
    public enum Operation: String, Codable, Sendable, CaseIterable {
        case createProject, createTask, editTask, appendNote
        public var title: String {
            switch self {
            case .createProject: return "New project"
            case .createTask: return "New task"
            case .editTask: return "Edit task"
            case .appendNote: return "Append note"
            }
        }
    }
    public struct TaskState: Codable, Equatable, Sendable {
        public let title: String
        @CivilDay public private(set) var day: Date?
        public let minute: Int?
        public let duration: Int
        @CivilDay public private(set) var deadline: Date?
        public let priority: Int
        public let tags: [String]
        public let projectID: UUID?
        public let waitsFor: [UUID]
        // Some older records stored [] explicitly. Preserve that detail on
        // reversal even though the normal WorkItem setter normalizes to nil.
        private let explicitEmptyLinks: Bool?
        public let reminder: Int?

        init(_ item: WorkItem) {
            title = item.title
            day = item.day
            minute = item.minute
            duration = item.duration
            deadline = item.deadline
            priority = item.priority
            tags = item.tags
            projectID = item.projectID
            waitsFor = item.waitsFor
            explicitEmptyLinks = item.prerequisites == [] ? true : nil
            reminder = item.reminder
        }

        func updating(_ item: WorkItem) -> WorkItem {
            var changed = item
            changed.title = title
            changed.day = day
            changed.minute = minute
            changed.duration = duration
            changed.deadline = deadline
            changed.priority = priority
            changed.tags = tags
            changed.projectID = projectID
            if item.waitsFor != waitsFor { changed.waitsFor = waitsFor }
            if explicitEmptyLinks == true && waitsFor.isEmpty { changed.prerequisites = [] }
            return changed
        }
    }
    public struct NoteAppend: Codable, Equatable, Sendable {
        public let excerpt: String
        public let addition: String
        let hadText: Bool
        let lastUpdate: Date
        let version: String
        var suffix: String { (hadText ? "\n\n" : "") + addition }
    }
    public struct Reference: Codable, Equatable, Sendable, Identifiable {
        public enum Kind: String, Codable, Sendable {
            case task, project
        }
        public let kind: Kind
        public let id: UUID
        public let title: String
        public let done: Bool
        let sequence: Int64
    }
    public struct Row: Codable, Equatable, Sendable, Identifiable {
        public var id: String { key }
        public let key: String
        public let reason: String
        public let operation: Operation
        public let recordID: UUID
        public let title: String
        public let before: TaskState?
        public let after: TaskState?
        public let note: NoteAppend?
        public let requires: [String]
        public let references: [Reference]
        let priorSequence: Int64?
        public var isCreation: Bool { operation == .createProject || operation == .createTask }
    }
    public struct Applied: Codable, Equatable, Sendable {
        public let key: String
        let sequence: Int64
    }

    public let id: UUID
    public let createdAt: Date
    public let title: String
    public let author: String
    public let reason: String
    public let rows: [Row]
    let requestDigest: String
    public internal(set) var state: State = .pending
    public internal(set) var decidedAt: Date?
    public internal(set) var applied: [Applied] = []
    public var selected: Set<String> { Set(applied.map(\.key)) }
    public var isPartial: Bool { !applied.isEmpty && rows.count != applied.count }

    public func name(of id: UUID, in row: Row) -> String {
        if let local = rows.first(where: { $0.recordID == id && $0.isCreation }) {
            return local.title
        }
        return row.references.first { $0.id == id }?.title ?? "Unavailable"
    }
    public static func sorted(_ items: [Self]) -> [Self] {
        items.sorted { lhs, rhs in
            let a = lhs.decidedAt ?? lhs.createdAt, b = rhs.decidedAt ?? rhs.createdAt
            return a == b ? lhs.id.uuidString < rhs.id.uuidString : a > b
        }
    }
}

/// A desktop review is immutable. The selection can be changed locally.
/// Commit repeats these checks on one database transaction.
public struct ProposalReview: Sendable {
    public let proposal: ChangeProposal
    public let conflicts: [String: String]
    let slots: [ProposalSlot]
    let plannedMinutes: [Date: Int]
    let sequence: Int64
    public var allKeys: Set<String> { Set(proposal.rows.map(\.key)) }

    public func issues(for selected: Set<String>) -> [String: String] {
        var problems = [String: String]()
        for row in proposal.rows where selected.contains(row.key) {
            if let conflict = conflicts[row.key] {
                problems[row.key] = conflict
                continue
            }
            if let missing = row.requires.first(where: { !selected.contains($0) || problems[$0] != nil }) {
                let title = proposal.rows.first { $0.key == missing }?.title ?? missing
                problems[row.key] = selected.contains(missing)
                    ? "Resolve “\(title)” first." : "Include “\(title)” or skip this change."
            }
        }
        return problems
    }

    public func readyKeys() -> Set<String> {
        let blocked = issues(for: allKeys)
        return allKeys.filter { blocked[$0] == nil }
    }
}
