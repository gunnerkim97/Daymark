import Foundation

/// Reusable, independent task data. Calendar offsets are civil days from the
/// chosen start, never seconds. Clock times and automation stay out of copies.
public struct TriageRow: Codable, Identifiable, Equatable, Sendable {
    public var id = UUID()
    public var title: String
    public var notes = ""
    public var steps: [String] = []
    public var tags: [String] = []
    public var duration: Int
    public var priority = 0
    public var dayOffset: Int?
    public var deadlineOffset: Int?

    public init(_ title: String, duration: Int = 30, dayOffset: Int? = nil) {
        self.title = title
        self.duration = duration
        self.dayOffset = dayOffset
    }

    public func date(for offset: Int?, from start: Date, calendar: Calendar = .current) -> Date? {
        guard let offset, TriageTemplate.offsets.contains(offset),
              let value = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: start)) else { return nil }
        // A civil date in storage must round-trip as a four-digit Gregorian year.
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.era, .year], from: value)
        guard parts.era == 1, (1...9999).contains(parts.year ?? 0) else { return nil }
        return value
    }

    public func validated() throws -> TriageRow {
        var row = self
        row.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !row.title.isEmpty else { throw DaymarkError("Give each task a title.") }
        guard (1...1440).contains(duration) else {
            throw DaymarkError("Enter an estimate of 1 to 1,440 minutes for “\(row.title)”.")
        }
        guard (0...3).contains(priority) else {
            throw DaymarkError("Choose a priority for “\(row.title)”.")
        }
        for offset in [dayOffset, deadlineOffset].compactMap({ $0 }) where !TriageTemplate.offsets.contains(offset) {
            throw DaymarkError("Use day offsets between 0 and \(TriageTemplate.offsets.upperBound).")
        }
        guard (dayOffset ?? 0) <= (deadlineOffset ?? Int.max) else {
            throw DaymarkError("Choose a deadline on or after the planned day for “\(row.title)”.")
        }
        row.steps = steps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var seen = Set<String>()
        row.tags = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        return row
    }
}

public struct TriageTemplate: Record {
    public static let kind = "taskTemplate"
    public static let offsets = 0...3650
    public static let maxRows = 200
    public var id = UUID()
    public var name: String
    public var rows: [TriageRow]

    public init(name: String, rows: [TriageRow]) {
        self.name = name
        self.rows = rows
    }

    public init(name: String, tasks: [WorkItem], calendar: Calendar = .current) {
        self.name = name
        let anchor = tasks.flatMap { [$0.day, $0.deadline].compactMap { $0 } }.min()
        func offset(_ date: Date?) -> Int? {
            guard let anchor, let date else { return nil }
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: anchor),
                                           to: calendar.startOfDay(for: date)).day
        }
        rows = tasks.map { task in
            var row = TriageRow(task.title, duration: task.duration, dayOffset: offset(task.day))
            row.notes = task.notes
            row.steps = task.steps.map(\.title)
            row.tags = task.tags
            row.priority = task.priority
            row.deadlineOffset = offset(task.deadline)
            return row
        }
    }

    public func validated() throws -> TriageTemplate {
        var result = self
        result.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.name.isEmpty else { throw DaymarkError("Name this template.") }
        guard (1...Self.maxRows).contains(rows.count) else {
            throw DaymarkError("Choose between one and \(Self.maxRows) tasks.")
        }
        guard Set(rows.map(\.id)).count == rows.count else {
            throw DaymarkError("This template contains duplicate rows. Recreate the affected tasks.")
        }
        result.rows = try rows.map { try $0.validated() }
        return result
    }

    public func preview(start: Date, projectID: UUID? = nil, calendar: Calendar = .current, now: Date = Date()) throws -> [WorkItem] {
        try validated().rows.map { row in
            var task = WorkItem(title: row.title)
            task.notes = row.notes
            task.projectID = projectID
            task.tags = row.tags
            task.day = row.date(for: row.dayOffset, from: start, calendar: calendar)
            task.duration = row.duration
            task.deadline = row.date(for: row.deadlineOffset, from: start, calendar: calendar)
            guard row.dayOffset == nil || task.day != nil, row.deadlineOffset == nil || task.deadline != nil else {
                throw DaymarkError("The dates for “\(row.title)” are out of range. Choose a different start date.")
            }
            task.priority = row.priority
            task.steps = row.steps.map { Step(title: $0) }
            task.createdAt = now
            return task
        }
    }
}

extension Triage {
    public enum Destination: Equatable, Sendable {
        case unassigned
        case existing(UUID)
        case newProject(String)
    }

    public struct Creation: Sendable {
        public let tasks: [WorkItem]
        public let newProject: Project?
    }

    @discardableResult
    public func saveTemplate(_ value: TriageTemplate, replacing previous: TriageTemplate? = nil) throws -> TriageTemplate {
        let clean = try value.validated()
        return try database.transaction {
            if let previous {
                guard previous.id == clean.id else { throw DaymarkError("Choose the original template to update.") }
                try checked(previous)
            } else if try database.get(TriageTemplate.self, id: clean.id) != nil {
                throw DaymarkError("This template already exists. Open it again to update.")
            }
            try database.save(clean)
            return clean
        }
    }

    public func deleteTemplate(_ value: TriageTemplate) throws {
        try database.transaction {
            try checked(value)
            try database.delete(TriageTemplate.self, id: value.id)
        }
    }

    /// The preview is a local draft. Creating its tasks never edits the saved template.
    @discardableResult
    public func create(_ draft: TriageTemplate, start: Date, destination: Destination, now: Date = Date()) throws -> Creation {
        try database.transaction {
            let id: UUID?
            var project: Project?
            switch destination {
            case .unassigned:
                id = nil
            case .existing(let projectID):
                try requireProject(projectID)
                id = projectID
            case .newProject(let raw):
                let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { throw DaymarkError("Name your project.") }
                guard try !database.all(Project.self).contains(where: { !$0.archived && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                    throw DaymarkError("A project already has that name. Choose the existing project or rename this one.")
                }
                let fresh = Project(name: name)
                try database.save(fresh)
                project = fresh
                id = fresh.id
            }
            let tasks = try draft.preview(start: start, projectID: id, calendar: calendar, now: now)
            for task in tasks.reversed() { try database.storeTask(task) }
            return Creation(tasks: tasks, newProject: project)
        }
    }

    public func undo(_ result: Creation) throws {
        try database.transaction {
            let ids = Set(result.tasks.map(\.id))
            for task in result.tasks { try checked(task) }
            try ensureUnlinked(ids, createdProject: result.newProject?.id)
            if let project = result.newProject {
                try checked(project)
                guard try !database.all(WorkItem.self).contains(where: { $0.projectID == project.id && !ids.contains($0.id) }) else {
                    throw DaymarkError("The new project has more tasks. Your work was kept.")
                }
                try database.delete(Project.self, id: project.id)
            }
            for task in result.tasks { try database.delete(WorkItem.self, id: task.id) }
        }
    }
}
