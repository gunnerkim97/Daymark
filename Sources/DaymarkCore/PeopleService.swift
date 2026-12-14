import Foundation

/// People owns the relationship and the original promise. A linked task
/// has its own dates, progress and project. Resolving one never edits the other.
public struct PeopleService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public struct Change: Sendable {
        public let before: PersonRecord?
        public let after: PersonRecord?
        public let createdTask: WorkItem?
        fileprivate init(_ before: PersonRecord?, _ after: PersonRecord?, task: WorkItem? = nil) {
            self.before = before
            self.after = after
            createdTask = task
        }
    }

    @discardableResult
    public func save(_ value: PersonRecord, replacing original: PersonRecord?, now: Date = Date(),
                     reviewedTask: WorkItem? = nil, reviewedNote: Note? = nil) throws -> Change {
        try value.validate()
        if let original {
            guard original.id == value.id, original.added == value.added else {
                throw DaymarkError("Choose the original person before saving changes.")
            }
        }
        // A previous day's conversation can appear a day ahead after travel.
        // Leave unchanged dates intact when changing other fields.
        let savedDates = Dictionary((original?.conversations ?? []).map { ($0.id, $0.day) },
                                    uniquingKeysWith: { first, _ in first })
        let today = Calendar.current.startOfDay(for: now)
        for log in value.conversations where log.day > today && savedDates[log.id] != log.day {
            throw DaymarkError("Log conversations for today or earlier.")
        }
        return try database.transaction {
            let check = Triage(database: database)
            if let original { try check.checked(original) }
            else if try database.get(PersonRecord.self, id: value.id) != nil {
                throw DaymarkError("This person already exists. Reopen the record to edit it.")
            }
            if let reviewedTask { try check.checked(reviewedTask) }
            if let reviewedNote { try check.checked(reviewedNote) }
            for id in value.relatedTasks.subtracting(original?.relatedTasks ?? []) {
                guard try database.get(WorkItem.self, id: id) != nil else {
                    throw DaymarkError("That task is no longer available. Choose another.")
                }
            }
            for id in Set(value.noteIDs).subtracting(original?.noteIDs ?? []) {
                guard try database.get(Note.self, id: id) != nil else {
                    throw DaymarkError("That note is no longer available. Choose another.")
                }
            }
            try database.save(value)
            return Change(original, value)
        }
    }

    @discardableResult
    public func remove(_ original: PersonRecord) throws -> Change {
        try database.transaction {
            _ = try Triage(database: database).checked(original)
            try database.delete(PersonRecord.self, id: original.id)
            return Change(original, nil)
        }
    }

    public static func matches(_ item: WorkItem, title: String) -> Bool {
        !item.isDone && item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            .localizedCaseInsensitiveCompare(title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }

    /// Send just the title and deadline to the Inbox. A repeated click with
    /// an old snapshot fails inside the same transaction as task creation.
    @discardableResult
    public func makeTask(for id: UUID, in person: PersonRecord, allowDuplicate: Bool = false) throws -> Change {
        try database.transaction {
            var next = try Triage(database: database).checked(person)
            guard let index = next.followUps.firstIndex(where: { $0.id == id }),
                  next.followUps[index].resolvedAt == nil, next.followUps[index].taskID == nil else {
                throw DaymarkError("Choose an open follow-up without a linked task.")
            }
            let original = next.followUps[index]
            if !allowDuplicate, try database.all(WorkItem.self).contains(where: { Self.matches($0, title: original.title) }) {
                throw DaymarkError("An open task has this title. Link it or choose a separate task after review.")
            }
            var task = WorkItem(title: original.title)
            task.deadline = original.due
            try database.storeTask(task)
            next.followUps[index].taskID = task.id
            try save(next, replacing: person)
            return Change(person, next, task: task)
        }
    }

    public func undo(_ receipt: Change) throws {
        try database.transaction {
            let check = Triage(database: database)
            if let after = receipt.after {
                try check.checked(after)
            } else if let before = receipt.before, try database.get(PersonRecord.self, id: before.id) != nil {
                throw DaymarkError("This person has already been restored.")
            }
            if let before = receipt.before {
                try database.save(before)
            } else if let after = receipt.after {
                try database.delete(PersonRecord.self, id: after.id)
            }
            if let task = receipt.createdTask {
                try check.checked(task)
                try check.ensureUnlinked([task.id])
                try database.delete(WorkItem.self, id: task.id)
            }
        }
    }
}
