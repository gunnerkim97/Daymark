import Foundation

/// One rule belongs to one work situation. Nil is an exact match for no project.
public enum BeforeMoment: String, Equatable, Codable, Sendable, CaseIterable, Identifiable {
    case focus, agent
    public var id: String { rawValue }
    public var name: String { self == .focus ? "Focus" : "Agent request" }
    var module: String { self == .focus ? "focus" : "agents" }
}

public enum BeforeCondition: Equatable, Hashable, Codable, Sendable {
    case task(UUID)
    case tag(String)
    case project

    public static func normalize(_ tag: String) -> String {
        var value = MemoryKey.normalize(tag)
        if value.hasPrefix("#") { value.removeFirst() }
        return value
    }

    public static func tags(for task: WorkItem) -> [String] {
        var seen = Set<String>()
        return task.tags.map(normalize).filter {
            !$0.isEmpty && $0.count <= 100 && MemoryExtraction.safeText($0) && MemoryScreen.allowed($0)
                && seen.insert($0).inserted
        }
    }

    public func matches(_ task: WorkItem) -> Bool {
        switch self {
        case .task(let id): task.id == id
        case .tag(let tag): Self.tags(for: task).contains(tag)
        case .project: task.projectID != nil
        }
    }
}

/// Link to one explicitly confirmed revision and one precise observation.
/// Titles, instructions and quoted source material are resolved at read time.
public struct BeforeReference: Codable, Hashable, Sendable {
    public let factID: String
    let revision: String
    let evidenceID: String
    let confirmationID: UUID
}

public enum BeforeInstruction: Equatable, Codable, Sendable {
    case personal(String)
    case memory(BeforeReference)

    var validated: BeforeInstruction? {
        switch self {
        case .personal(let raw):
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 240, text.utf8.count <= 1_200,
                  !text.contains(where: \.isNewline), !text.contains("\t"),
                  MemoryExtraction.safeText(text), MemoryScreen.allowed(text) else { return nil }
            return .personal(text)
        case .memory: return self
        }
    }
    var reference: BeforeReference? {
        if case .memory(let item) = self { return item }
        return nil
    }
}

public enum BeforeDecision: String, Equatable, Codable, Sendable {
    case checked, skipped, dismissed
    public var name: String {
        switch self {
        case .checked: "Checked"
        case .skipped: "Skipped once"
        case .dismissed: "Retired for task"
        }
    }
}

struct BeforeMark: Codable, Equatable, Sendable {
    let taskID: UUID
    let sequence: Int64
    let decision: BeforeDecision
    let when: Date
    let attempts: String?

    func current(_ sequence: Int64, attempts: String?, now: Date, calendar: Calendar) -> Bool {
        switch decision {
        case .dismissed:
            // Durable only for this task ID under this rule. A repeating
            // successor receives a fresh ID, hence its own decision.
            return true
        case .checked:
            return self.sequence == sequence
        case .skipped:
            return self.sequence == sequence && calendar.isDate(when, inSameDayAs: now)
                && attempts != nil && self.attempts == attempts
        }
    }
}

public struct BeforeRule: Record {
    public static let kind = "beforeRule"
    public let id: UUID
    public internal(set) var revision: UUID
    public let created: Date
    public let moment: BeforeMoment
    public let projectID: UUID?
    public let condition: BeforeCondition
    public let instruction: BeforeInstruction
    public internal(set) var retired: Bool
    public internal(set) var shareCounts: Bool
    var marks: [BeforeMark]

    public var fromMemory: Bool { instruction.reference != nil }
    public var hasResponses: Bool { !marks.isEmpty }

    public func matches(_ task: WorkItem) -> Bool {
        !retired && !task.isDone && task.projectID == projectID && condition.matches(task)
    }
}

/// These display values are short-lived. Never persist them with a check.
public struct BeforePassage: Equatable, Sendable, Identifiable {
    public let reference: BeforeReference
    public let statement: String
    public let category: MemoryClass
    public let title: String
    public let location: String
    public let quote: String
    public let validUntil: Date?
    public var id: BeforeReference { reference }
    public var label: String { category == .negative ? "Failed attempt" : "Method" }
}

public struct BeforeMatch: Identifiable, Equatable, Sendable {
    public struct ID: Hashable, Sendable {
        public let rule: UUID
        public let task: UUID
    }
    public let rule: BeforeRule
    public let projectName: String?
    public let task: WorkItem
    public let today: Bool
    public let decision: BeforeDecision?
    public let passage: BeforePassage?
    let sequence: Int64
    public var id: ID { ID(rule: rule.id, task: task.id) }
    public var text: String {
        switch rule.instruction {
        case .personal(let text): text
        case .memory: passage?.statement ?? ""
        }
    }
}

/// Explain one task against one displayed rule without writing a response.
/// A tag or project alone never authorizes a linked reminder.
public enum BeforeProbe: Equatable, Sendable {
    case pending
    case responded(BeforeDecision)
    case completed, otherProject, otherTag, otherTask, outsideMemory, unavailable
}

public struct BeforeTopic: Identifiable, Equatable, Sendable {
    public let rule: BeforeRule
    public let projectName: String?
    public let problem: String?
    public let passage: BeforePassage?
    public let matches: [BeforeMatch]
    public var id: UUID { rule.id }
    public var active: Bool { !rule.retired && problem == nil }

    /// Use a full board, or the preview of a rule, to try an open task.
    public func test(_ task: WorkItem) -> BeforeProbe {
        guard active else { return .unavailable }
        guard !task.isDone else { return .completed }
        guard task.projectID == rule.projectID else { return .otherProject }
        guard rule.condition.matches(task) else {
            if case .tag = rule.condition { return .otherTag }
            return .otherTask
        }
        guard let row = matches.first(where: { $0.task.id == task.id }) else {
            return rule.fromMemory ? .outsideMemory : .unavailable
        }
        guard row.task == task else { return .unavailable }
        return row.decision.map(BeforeProbe.responded) ?? .pending
    }

    public var text: String? {
        guard problem == nil else { return nil }
        if case .personal(let text) = rule.instruction { return text }
        return passage?.statement
    }
}

public struct BeforeBoard: Equatable, Sendable {
    public struct Job: Identifiable, Equatable, Sendable {
        public let task: WorkItem
        public let today: Bool
        public let projectName: String?
        public let sensitive: Bool
        public let matches: [BeforeMatch]
        public var pending: [BeforeMatch] { matches.filter { $0.decision == nil } }
        public var id: UUID { task.id }
    }
    public let topics: [BeforeTopic]
    public let jobs: [Job]
    public let validUntil: Date?
    public var pending: [Job] { jobs.filter { !$0.pending.isEmpty } }
    public var today: [Job] { pending.filter(\.today) }

    public struct Day: Equatable, Sendable, Identifiable {
        public let date: Date
        public let jobs: [Job]
        public var id: Date { date }
    }
    /// As on the Today list, either the plan or the deadline can qualify.
    /// Two dates on the same day are one job. Only checks still pending now
    /// contribute. Choosing any day, including a zero, opens its exact rows.
    public func week(from now: Date, calendar: Calendar = .current) -> [Day] {
        let first = calendar.startOfDay(for: now)
        var groups = [Date: [Job]]()
        for job in pending {
            let dates = Set([job.task.day, job.task.deadline].compactMap { $0.map(calendar.startOfDay(for:)) })
            for date in dates { groups[date, default: []].append(job) }
        }
        return (0..<7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: first) else { return nil }
            let start = calendar.startOfDay(for: day)
            return Day(date: start, jobs: groups[start] ?? [])
        }
    }
    public func job(_ id: UUID) -> Job? { jobs.first { $0.id == id } }
    public func topic(_ id: UUID) -> BeforeTopic? { topics.first { $0.id == id } }
}
