import CryptoKit
import Foundation

/// An editable, memory-only project. Temporary UUIDs keep prerequisite links
/// attached to the right row as a person adds, removes or reorders tasks.
public struct ProjectPlan: Equatable, Sendable {
    public static let limit = 24
    public static let colors = ["blue", "teal", "purple", "orange", "green", "red"]

    public struct Task: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public var title: String
        public var minutes: Int
        public var after: Set<UUID>
        public var milestone: Date?

        public init(_ title: String, minutes: Int = 30, after: Set<UUID> = [], milestone: Date? = nil) {
            self.title = title
            self.minutes = minutes
            self.after = after
            self.milestone = milestone
        }
    }

    public var name: String
    public var color: String
    public var tasks: [Task]
    public var linkSource = false
    public private(set) var source: Source?

    public init(name: String, color: String = "blue", tasks: [Task] = []) {
        self.name = name
        self.color = color
        self.tasks = tasks
    }

    /// Only a small fingerprint is retained during review. It is never
    /// appended to project details, exported or sent to another provider.
    public struct Source: Equatable, Sendable {
        public let id: UUID
        public let agent: String
        public let fingerprint: String

        init(_ run: AgentRun) throws {
            guard run.status == .completed, !run.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DaymarkError("Choose a completed run with a written answer.")
            }
            id = run.id
            agent = run.agent
            fingerprint = SHA256.hash(data: try Database.encoder().encode(run)).map { String(format: "%02x", $0) }.joined()
        }
    }

    public mutating func attach(_ run: AgentRun) throws {
        source = try Source(run)
    }

    public mutating func remove(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        for index in tasks.indices { tasks[index].after.remove(id) }
    }

    /// Earlier rows are the only valid targets for the link picker. Moving a
    /// row may change its display number but never deletes a confirmed link.
    public func canSwap(_ left: Int, _ right: Int) -> Bool {
        guard tasks.indices.contains(left), tasks.indices.contains(right), abs(left - right) == 1 else { return false }
        return !tasks[max(left, right)].after.contains(tasks[min(left, right)].id)
    }

    public struct Row: Identifiable, Equatable, Encodable, Sendable {
        public var id: Int { number }
        public let number: Int
        public let title: String
        public let minutes: Int
        public let after: [Int]
        @CivilDay public private(set) var milestone: Date?
    }

    /// A portable review contains only human-visible fields and local row
    /// numbers. UUID assignment and creation times happen after approval.
    public struct Review: Equatable, Encodable, Sendable {
        public let name: String
        public let color: String
        public let rows: [Row]
        public let sourceRunID: UUID?
        public var totalMinutes: Int { rows.reduce(0) { $0 + $1.minutes } }
        public var linkCount: Int { rows.reduce(0) { $0 + $1.after.count } }
        public var readyCount: Int { rows.filter { $0.after.isEmpty }.count }
        public var milestoneCount: Int { rows.filter { $0.milestone != nil }.count }
    }

    public func reviewed() throws -> Review {
        let name = self.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.valid(name), name.count <= 150 else { throw DaymarkError("Enter a one-line project name of up to 150 characters.") }
        guard Self.colors.contains(color) else { throw DaymarkError("Choose a project color.") }
        guard (1...Self.limit).contains(tasks.count) else { throw DaymarkError("Include 1 to \(Self.limit) tasks.") }
        guard !linkSource || source != nil else { throw DaymarkError("Choose an agent answer or remove its link.") }
        var rows = [Row]()
        var indices = [UUID: Int]()
        var titles = Set<String>()
        let calendar = Calendar(identifier: .gregorian)
        for (i, task) in tasks.enumerated() {
            let number = i + 1
            let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.valid(title), title.count <= 300 else {
                throw DaymarkError("Give task \(number) a one-line title of up to 300 characters.")
            }
            guard titles.insert(title.lowercased()).inserted else {
                throw DaymarkError("Task \(number) repeats a title. Rename or remove it.")
            }
            guard (1...1440).contains(task.minutes) else { throw DaymarkError("Choose 1 to 1,440 minutes for task \(number).") }
            var after = [Int]()
            for prerequisite in task.after {
                guard let index = indices[prerequisite] else {
                    throw DaymarkError("Choose earlier tasks as prerequisites for task \(number).")
                }
                after.append(index)
            }
            guard indices[task.id] == nil else { throw DaymarkError("A task is listed twice. Remove the copy.") }
            indices[task.id] = number
            let milestone = task.milestone.map(calendar.startOfDay(for:))
            if let milestone {
                guard calendar.component(.era, from: milestone) == 1,
                      (1...9999).contains(calendar.component(.year, from: milestone)) else {
                    throw DaymarkError("Check the date for milestone \(number).")
                }
            }
            rows.append(Row(number: number, title: title, minutes: task.minutes, after: after.sorted(), milestone: CivilDay(wrappedValue: milestone)))
        }
        return Review(name: name, color: color, rows: rows, sourceRunID: linkSource ? source?.id : nil)
    }

    static func valid(_ value: String) -> Bool {
        !value.isEmpty && !value.contains(where: \.isNewline) && !value.contains("\0") &&
            !value.unicodeScalars.contains { (0x202a...0x202e).contains($0.value) || (0x2066...0x2069).contains($0.value) }
    }
}
