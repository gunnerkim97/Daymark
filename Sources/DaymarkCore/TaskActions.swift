import Foundation

extension Database {
    /// A series advances by one visible occurrence. Reopening and completing it
    /// again must never create a second copy, even via another client.
    @discardableResult
    public func setCompleted(_ id: UUID, done: Bool, at now: Date = Date(), calendar: Calendar = .current) throws -> WorkItem {
        try transaction {
            guard var item = try get(WorkItem.self, id: id) else { throw DaymarkError("This task no longer exists.") }
            guard done != item.isDone else { return item }
            item.completedAt = done ? now : nil
            if done, item.nextID == nil,
               let nextDate = item.repetition.next(after: item.day ?? now, calendar: calendar) {
                var next = item
                next.id = UUID()
                next.waitsFor = []   // Links belong only to this occurrence.
                next.completedAt = nil
                next.createdAt = now
                next.day = nextDate
                if let deadline = item.deadline {
                    let offset = calendar.dateComponents([.day], from: calendar.startOfDay(for: item.day ?? now), to: deadline).day ?? 0
                    next.deadline = calendar.date(byAdding: .day, value: offset, to: nextDate)
                }
                next.steps = item.steps.map { Step(title: $0.title) }
                item.nextID = next.id
                try save(next)
            }
            try save(item)
            return item
        }
    }

    public func storeTask(_ item: WorkItem) throws {
        guard !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DaymarkError("Give this task a title.") }
        guard (1...1440).contains(item.duration), (0...3).contains(item.priority),
              item.minute.map({ item.day != nil && (0..<1440).contains($0) }) ?? true else {
            throw DaymarkError("Check the task’s time, duration and priority.")
        }
        if item.waitsFor.isEmpty {
            try save(item)
        } else {
            try transaction {
                let graph = TaskDependencies(try all(WorkItem.self))
                try graph.validate(change: item)
                try save(item)
            }
        }
    }
}

public struct TaskCapture: Sendable {
    public var task: WorkItem
    public var projectName: String?
    public var parsed = false

    /// Conservative, visible shortcuts. Text without an identifiable token
    /// is never changed. An all-token input stays a literal title.
    public init(_ text: String, now: Date = Date(), calendar: Calendar = .current) {
        var task = WorkItem(title: text)
        var remaining: [String] = []
        for word in text.split(whereSeparator: { $0.isWhitespace }).map(String.init) {
            let token = word.lowercased()
            if token == "today" || token == "tomorrow" {
                task.day = calendar.date(byAdding: .day, value: token == "today" ? 0 : 1, to: calendar.startOfDay(for: now))
            } else if word.hasPrefix("#"), word.count > 1 {
                task.tags.append(String(word.dropFirst()))
            } else if word.hasPrefix("+"), word.count > 1, word.dropFirst().first?.isLetter == true {
                projectName = String(word.dropFirst())
            } else if ["!","!!","!!!"].contains(token) {
                task.priority = token.count
            } else if token.hasSuffix("m"), let n = Int(token.dropLast()), (1...1440).contains(n) {
                task.duration = n
            } else if token.hasSuffix("h"), let n = Int(token.dropLast()), (1...24).contains(n) {
                task.duration = n * 60
            } else if token.contains(":"), token.count <= 5 {
                let parts = token.split(separator: ":", omittingEmptySubsequences: false)
                if parts.count == 2, (1...2).contains(parts[0].count), parts[1].count == 2,
                   parts.allSatisfy({ part in part.utf8.allSatisfy { (48...57).contains($0) } }), let hour = Int(parts[0]), let minute = Int(parts[1]), (0..<24).contains(hour), (0..<60).contains(minute) {
                    task.minute = hour * 60 + minute
                    if task.day == nil { task.day = calendar.startOfDay(for: now) }
                } else { remaining.append(word) }
            } else if let date = Self.date(token, calendar: calendar) {
                task.day = date
            } else { remaining.append(word) }
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if remaining.isEmpty {
            self.task = WorkItem(title: trimmed)
            projectName = nil
        } else {
            parsed = remaining.count != text.split(whereSeparator: { $0.isWhitespace }).count
            task.title = parsed ? remaining.joined(separator: " ") : trimmed
            self.task = task
        }
    }

    public static func date(_ token: String, calendar: Calendar = .current) -> Date? {
        let parts = token.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ part in part.utf8.allSatisfy { (48...57).contains($0) } }),
              let y = Int(parts[0]), y > 0, let m = Int(parts[1]), let d = Int(parts[2]),
              let day = calendar.date(from: DateComponents(year: y, month: m, day: d)),
              calendar.component(.month, from: day) == m, calendar.component(.day, from: day) == d else { return nil }
        return day
    }
}

public struct Reminder: Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let start: Date
    public let fireAt: Date

    public static func queue(_ tasks: [WorkItem], after now: Date = Date(), limit: Int = 60) -> [Reminder] {
        let future: [Reminder] = tasks.compactMap { task in
            guard !task.isDone, let offset = task.reminder, let start = task.start else { return nil }
            let time = start.addingTimeInterval(-Double(offset) * 60)
            guard time > now else { return nil }
            return Reminder(id: task.id, title: task.title, start: start, fireAt: time)
        }
        return Array(future.sorted {
            if $0.fireAt == $1.fireAt { return $0.id.uuidString < $1.id.uuidString }
            return $0.fireAt < $1.fireAt
        }.prefix(max(0, limit)))
    }
}
