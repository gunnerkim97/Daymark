import Foundation

public enum TaskViewState: String, CaseIterable, Codable, Sendable {
    case open, done, all, ready, waiting, repeating, todo, doing, hold
}

/// Planned days and deadlines are independent. "Next seven" starts at
/// today's local midnight, while "future" starts at tomorrow's midnight.
public enum TaskViewDate: String, CaseIterable, Codable, Sendable {
    case any, unset, set, past, today, tomorrow, future, nextSeven, thisWeek, nextWeek
}

public enum TaskViewTagMode: String, CaseIterable, Codable, Sendable {
    case any, all, exclude
}

/// A view stores criteria, never task copies. A saved project is identified
/// by UUID so renaming it updates the label without changing membership.
public struct TaskViewRule: Record {
    public static let kind = "taskView"
    public private(set) var id: UUID
    fileprivate var revision: UUID
    public var name: String
    public var pinned = true
    public var state: TaskViewState = .open
    public var planned: TaskViewDate = .any
    public var due: TaskViewDate = .any
    public var overdue = false
    public var todayList = false
    public var projectID: UUID?
    public var unassigned = false
    public var text = ""
    public var tags = [String]()
    public var tagMode: TaskViewTagMode = .any
    public var maxMinutes: Int?
    public var minPriority = 0

    public init(name: String = "") {
        id = UUID()
        revision = UUID()
        self.name = name
    }

    public func copy(named name: String) -> Self {
        var value = self
        value.name = name
        value.id = UUID()
        value.revision = UUID()
        return value
    }

    /// The three read-only examples can be opened by URL or ID even in a
    /// fresh workspace. Saving one creates a separate, editable copy.
    public static let starters: [Self] = {
        func starter(_ suffix: String, _ name: String) -> Self {
            var rule = Self(name: name)
            rule.id = UUID(uuidString: "01DAB52F-CE63-448C-9D51-20817225E1\(suffix)")!
            rule.revision = rule.id
            rule.pinned = false
            return rule
        }
        var minutes = starter("01", "Quick wins")
        minutes.maxMinutes = 15
        var coming = starter("02", "Due soon")
        coming.due = .nextSeven
        var first = starter("03", "Needs a plan")
        first.planned = .unset
        first.minPriority = 2
        var waiting = starter("04", "Waiting")
        waiting.state = .waiting
        return [minutes, coming, first, waiting]
    }()
    public var isStarter: Bool { Self.starters.contains { $0.id == id } }

    /// A blank name is allowed while previewing. Invalid criteria and
    /// missing projects fail closed instead of showing unrelated tasks.
    public func issue(projects: [Project]) -> String? {
        if let projectID {
            if unassigned { return "Choose a project or unassigned tasks." }
            if !projects.contains(where: { $0.id == projectID }) {
                return "This project is missing. Choose another project or clear this filter."
            }
        }
        if state == .done && overdue { return "Completed tasks cannot be overdue. Choose open tasks." }
        if let maxMinutes, !(1...1440).contains(maxMinutes) { return "Choose a duration between 1 and 1,440 minutes." }
        if !(0...3).contains(minPriority) { return "Choose a priority from 0 to 3." }
        if text.utf8.count > 16_384 || text.contains("\0") { return "Enter a shorter search phrase." }
        if tags.count > 1000 || tags.contains(where: { $0.utf8.count > 4096 || $0.contains("\0") }) {
            return "Use up to 1,000 tags of 4 KB each."
        }
        if !tags.isEmpty && cleanedTags.isEmpty { return "Enter a tag or clear the tag field." }
        return nil
    }

    private var cleanedTags: [String] { LibraryDocuments.tags(tags.joined(separator: ",")) }

    /// Preserve the source order so a list or board can apply its own sort.
    public func filter(_ tasks: [WorkItem], projects: [Project], now: Date = Date(),
                       calendar: Calendar = .current) -> [WorkItem] {
        guard issue(projects: projects) == nil else { return [] }
        let predicate = TaskViewPredicate(self, tasks: tasks, tags: cleanedTags, now: now, calendar: calendar)
        return tasks.filter(predicate.matches)
    }

    /// Sidebar counts share exactly the same predicate without allocating a
    /// list of matching records for every pinned view.
    public func count(_ tasks: [WorkItem], projects: [Project], now: Date = Date(),
                      calendar: Calendar = .current) -> Int {
        guard issue(projects: projects) == nil else { return 0 }
        let predicate = TaskViewPredicate(self, tasks: tasks, tags: cleanedTags, now: now, calendar: calendar)
        return tasks.reduce(0) { count, task in count + (predicate.matches(task) ? 1 : 0) }
    }

    fileprivate func preparingToSave() throws -> Self {
        var value = self
        value.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.name.isEmpty, value.name.count <= 120,
              !value.name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw DaymarkError("Use a single line of up to 120 characters for the view name.")
        }
        value.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        value.tags = cleanedTags
        value.revision = UUID()
        return value
    }
}

public struct TaskViewStore: Sendable {
    private let database: Database
    public init(database: Database) { self.database = database }

    /// Check both the project and the exact revision inside the transaction.
    /// A stale editor can always save a copy with a fresh ID and name.
    @discardableResult
    public func save(_ rule: TaskViewRule, replacing original: TaskViewRule? = nil) throws -> TaskViewRule {
        try database.transaction {
            guard !rule.isStarter else { throw DaymarkError("Save a copy to customize this starter view.") }
            let stored = try database.get(TaskViewRule.self, id: rule.id)
            guard stored == original else { throw DaymarkError("This view changed elsewhere. Reopen it or save a copy.") }
            let projects = try database.all(Project.self)
            if let issue = rule.issue(projects: projects) { throw DaymarkError(issue) }
            let saved = try rule.preparingToSave()
            if let issue = saved.issue(projects: projects) { throw DaymarkError(issue) }
            let existing = try database.all(TaskViewRule.self) + TaskViewRule.starters
            if existing.contains(where: { $0.id != rule.id && $0.name.localizedCaseInsensitiveCompare(saved.name) == .orderedSame }) {
                throw DaymarkError("A view already uses that name. Give this one a different name.")
            }
            try database.save(saved)
            return saved
        }
    }

    public func delete(_ rule: TaskViewRule) throws {
        try database.transaction {
            guard !rule.isStarter, try database.get(TaskViewRule.self, id: rule.id) == rule else {
                throw DaymarkError("This view changed. Review its latest settings before removing it.")
            }
            try database.delete(TaskViewRule.self, id: rule.id)
        }
    }
}
