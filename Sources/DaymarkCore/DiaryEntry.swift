import Foundation

/// Like a Briefing, an entry belongs to one Gregorian calendar date even
/// after a move. A task's completion remains an instant in local time.
public enum DiaryDay {
    public static func calendar(_ local: Calendar = .current) -> Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = local.timeZone
        value.firstWeekday = local.firstWeekday
        return value
    }

    public static func key(_ date: Date, calendar local: Calendar = .current) -> String {
        AgentUsageReport.dayKey(date, calendar: calendar(local))
    }

    public static func date(_ key: String, calendar local: Calendar = .current) -> Date? {
        TaskCapture.date(key, calendar: calendar(local))
    }

    static func identity(_ key: String) -> UUID? {
        // Validate in UTC so a historical jump across the date line in the
        // reader's time zone cannot invalidate an otherwise valid backup.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard TaskCapture.date(key, calendar: utc) != nil else { return nil }
        return UUID(uuidString: "81654403-681F-4D49-ADF7-1117" + key.filter(\.isNumber))
    }
}

/// A link records what was selected, never a second copy of the source text.
public struct DiaryLink: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case completed, planned, focus, intention, highlight, nextStep, entry
    }
    public let kind: Kind
    public let sourceID: UUID
    public let dayKey: String
    public let fingerprint: String
    public var id: String { kind.rawValue + "-" + sourceID.uuidString }

    func valid(for day: String) -> Bool {
        guard let dayID = DiaryDay.identity(dayKey),
              fingerprint.utf8.count == 64,
              fingerprint.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return false }
        if kind == .entry { return sourceID == dayID && dayKey < day }
        return dayKey <= day
    }
}

/// Private journal text. Keep this separate from DailyRecord, which can
/// contribute to shared weekly notes. Never use this as a general Note.
public struct DiaryEntry: Record {
    public static let kind = "diaryEntry"
    public static let linkLimit = 64
    public let id: UUID
    public let dayKey: String
    public var title = ""
    public var text = ""
    public var links: [DiaryLink] = []
    public fileprivate(set) var revision: UUID?

    public init(day: Date, calendar: Calendar = .current) {
        dayKey = DiaryDay.key(day, calendar: calendar)
        id = DiaryDay.identity(dayKey) ?? UUID()
    }

    public var hasWords: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var heading: String {
        if let first = title.split(whereSeparator: \.isNewline).first, !first.trimmingCharacters(in: .whitespaces).isEmpty {
            return String(first)
        }
        return text.split(whereSeparator: \.isNewline).first.map { String($0.prefix(130)) } ?? "Untitled"
    }

    public mutating func append(_ paragraph: String, sources: [DiaryLink]) throws {
        let clean = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw DaymarkError("Choose some text to add.") }
        var next = self
        if !text.isEmpty {
            if !text.hasSuffix("\n") { next.text += "\n" }
            if !next.text.hasSuffix("\n\n") { next.text += "\n" }
        }
        next.text += clean
        for link in sources where !next.links.contains(where: { $0.id == link.id }) {
            next.links.append(link)
        }
        try next.validate(published: false)
        self = next
    }

    func validate(published: Bool = true) throws {
        guard id == DiaryDay.identity(dayKey), links.count <= Self.linkLimit,
              Set(links.map(\.id)).count == links.count,
              links.allSatisfy({ $0.valid(for: dayKey) }) else {
            throw DaymarkError("Choose a valid diary date and up to 64 distinct sources.")
        }
        guard !published || (revision != nil && hasWords) else {
            throw DaymarkError("Write a title or a few words before saving the entry.")
        }
        guard title.utf8.count <= 4_096, text.utf8.count <= 512_000, !title.contains("\0"), !text.contains("\0") else {
            throw DaymarkError("Use up to 4 KB for the title and 512 KB for the entry. Remove any null characters.")
        }
    }

    public func delete(in db: Database) throws {
        try db.transaction {
            guard revision != nil, try db.get(Self.self, id: id) == self else {
                throw DaymarkError("The saved entry changed. Read it again before deleting.")
            }
            try db.delete(Self.self, id: id)
        }
    }
}

/// Keep recovery writes and confirmed entries separate. Multiple editors can
/// hold independent drafts of the same day. A save replaces only its own base
/// revision and removes only the draft that was just committed.
public struct DiaryDraft: Record {
    public static let kind = "diaryDraft"
    public let id: UUID
    public var entry: DiaryEntry
    public private(set) var revision: UUID?

    public init(_ entry: DiaryEntry) {
        self.id = UUID()
        self.entry = entry
    }

    private func check(_ db: Database) throws {
        guard try db.get(Self.self, id: id)?.revision == revision else {
            throw DaymarkError("This draft changed in another window. Keep a separate draft to preserve both versions.")
        }
    }

    public func checkpoint(in db: Database) throws -> Self {
        // An unfinished draft may temporarily exceed the saved-entry size.
        // Preserve the text if at all possible, including whitespace and IME input.
        guard entry.id == DiaryDay.identity(entry.dayKey) else { throw DaymarkError("Pick a valid date.") }
        return try db.transaction {
            try check(db)
            var next = self
            next.revision = UUID()
            try db.save(next)
            return next
        }
    }

    public func discard(in db: Database) throws {
        try db.transaction {
            try check(db)
            if revision != nil { try db.delete(Self.self, id: id) }
        }
    }

    /// Accept the latest saved version as the new base after showing both texts.
    /// A still newer save will block this one too.
    public func resolving(against saved: DiaryEntry?, combine: Bool) throws -> Self {
        guard saved == nil || (saved?.id == entry.id && saved?.revision != nil) else {
            throw DaymarkError("Choose the saved entry for this day.")
        }
        var value = self
        value.entry.revision = saved?.revision
        if combine, var merged = saved {
            let parts = [entry.title == merged.title ? "" : entry.title, entry.text].filter { !$0.isEmpty }
            if !parts.isEmpty { try merged.append(parts.joined(separator: "\n"), sources: entry.links) }
            value.entry = merged
        }
        return value
    }

    public func commit(in db: Database) throws -> DiaryEntry {
        var next = entry
        next.revision = UUID()
        try next.validate()
        return try db.transaction {
            try check(db)
            guard try db.get(DiaryEntry.self, id: entry.id)?.revision == entry.revision else {
                throw DaymarkError("A different version was saved. Compare it with your draft before saving.")
            }
            try db.save(next)
            if revision != nil { try db.delete(Self.self, id: id) }
            return next
        }
    }
}
