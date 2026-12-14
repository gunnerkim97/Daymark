import Foundation

/// All import paths end in this typed allowlist. A backup can contain profiles,
/// schedules and preferences, but no import path can write records of those kinds.
struct ArchiveContent: Codable, Sendable {
    var format = "daymark.workspace"
    var version = 1
    var exportedAt = Date()
    var projects: [Project] = []
    var tasks: [WorkItem] = []
    var notes: [Note] = []
    var reflections: [DailyRecord] = []
    var focusHistory: [FocusSession] = []
    var questions: [ResearchQuestion] = []

    init() {}

    init(reading db: Database, tasksOnly: Bool = false) throws {
        projects = try db.all(Project.self)
        tasks = try db.all(WorkItem.self)
        if tasksOnly {
            let used = Set(tasks.compactMap(\.projectID))
            projects.removeAll { !used.contains($0.id) }
            return
        }
        notes = try db.all(Note.self)
        reflections = try db.all(DailyRecord.self)
        focusHistory = try db.all(FocusSession.self)
        questions = try db.all(ResearchQuestion.self)
    }

    var count: Int {
        projects.count + tasks.count + notes.count + reflections.count + focusHistory.count + questions.count
    }

    var identifiers: [ArchiveSection: Set<UUID>] {
        [.projects: Set(projects.map(\.id)), .tasks: Set(tasks.map(\.id)), .notes: Set(notes.map(\.id)),
         .reflections: Set(reflections.map(\.id)), .focus: Set(focusHistory.map(\.id)), .research: Set(questions.map(\.id))]
    }
}

public enum ArchiveFormat: String, CaseIterable, Sendable {
    case json, csv, sqlite
}

public enum ArchiveSection: String, CaseIterable, Sendable {
    case projects = "Projects", tasks = "Tasks", notes = "Notes", reflections = "Reflections"
    case focus = "Focus history", research = "Research"
}

public struct ArchiveCount: Identifiable, Sendable {
    public let id: ArchiveSection
    public let added: Int
    public let unchanged: Int
    public let conflicts: Int
    public var total: Int { added + unchanged + conflicts }
}

public struct ArchiveConflict: Sendable {
    public let section: ArchiveSection
    public let title: String
}

public struct ArchivePreview: Sendable, Identifiable {
    public let id = UUID()
    public let counts: [ArchiveCount]
    public let conflicts: [ArchiveConflict]
    public let skippedTimers: Int
    public let ignoredColumns: [String]
    public let samples: [String]
    public var additions: Int { counts.reduce(0) { $0 + $1.added } }

    fileprivate let database: Database
    fileprivate let version: Int64
    fileprivate let incoming: ArchiveContent
    private let links: [Link: Int]

    private struct Link: Hashable, Sendable {
        let owner: ArchiveSection
        let target: ArchiveSection
        let available: Bool
    }

    fileprivate init(_ source: ArchiveContent, local: ArchiveContent, db: Database, version: Int64,
                     ignored: [String]) throws {
        self.database = db
        self.version = version
        self.ignoredColumns = ignored
        let localIDs = local.identifiers
        let allIDs = localIDs.values.reduce(into: Set<UUID>()) { $0.formUnion($1) }
        var counts = [ArchiveCount]()
        var conflicts = [ArchiveConflict]()
        var draft = ArchiveContent()

        func compare<T: Record>(_ section: ArchiveSection, _ rows: [T], _ saved: [T],
                                additionalConflict: (T) -> Bool = { _ in false },
                                name: (T) -> String) -> [T] {
            let byID = Dictionary(saved.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var additions = [T]()
            var same = 0
            for row in rows {
                if byID[row.id] == row { same += 1 }
                else if allIDs.contains(row.id) || additionalConflict(row) {
                    if conflicts.count < 8 {
                        conflicts.append(ArchiveConflict(section: section, title: String(name(row).prefix(96))))
                    }
                } else { additions.append(row) }
            }
            if !rows.isEmpty {
                counts.append(.init(id: section, added: additions.count, unchanged: same,
                                    conflicts: rows.count - additions.count - same))
            }
            return additions
        }

        draft.projects = compare(.projects, source.projects, local.projects) { $0.name }
        draft.tasks = compare(.tasks, source.tasks, local.tasks) { $0.title }
        // Individually valid graphs can form a loop when missing tasks are recovered.
        if draft.tasks.contains(where: { !$0.waitsFor.isEmpty }) {
            try TaskDependencies(local.tasks + draft.tasks).checkForCycles()
        }
        draft.notes = compare(.notes, source.notes, local.notes) { $0.title }
        var seenDays = Set(local.reflections.map { Calendar.current.startOfDay(for: $0.day) })
        draft.reflections = compare(.reflections, source.reflections, local.reflections, additionalConflict: {
            !seenDays.insert(Calendar.current.startOfDay(for: $0.day)).inserted
        }) { $0.day.formatted(date: .abbreviated, time: .omitted) }
        self.skippedTimers = source.focusHistory.filter(\.active).count
        draft.focusHistory = compare(.focus, source.focusHistory.filter { !$0.active }, local.focusHistory) { $0.title }
        draft.questions = compare(.research, source.questions, local.questions) { $0.title }
        self.samples = draft.tasks.prefix(3).map { String($0.title.prefix(90)) }
        self.incoming = draft
        self.links = Self.linkCounts(draft, existing: localIDs)
        self.counts = counts
        self.conflicts = conflicts
    }

    /// Include available dependencies whenever possible. A deliberate partial
    /// restore can leave historical IDs unresolved until another import.
    public func unresolvedLinks(in sections: Set<ArchiveSection>) -> Int {
        links.reduce(into: 0) { total, entry in
            let link = entry.key
            if sections.contains(link.owner), !link.available || !sections.contains(link.target) {
                total += entry.value
            }
        }
    }

    // Count links once off the main thread. Selection changes in the sheet
    // can then update immediately, even for a large library.
    private static func linkCounts(_ draft: ArchiveContent, existing: [ArchiveSection: Set<UUID>]) -> [Link: Int] {
        let proposed = draft.identifiers
        var counts = [Link: Int]()
        func reference(_ owner: ArchiveSection, _ target: ArchiveSection, _ id: UUID?) {
            guard let id, existing[target]?.contains(id) != true else { return }
            let link = Link(owner: owner, target: target, available: proposed[target]?.contains(id) == true)
            counts[link, default: 0] += 1
        }
        for project in draft.projects {
            for value in project.milestones ?? [] { reference(.projects, .tasks, value.taskID) }
        }
        for task in draft.tasks {
            reference(.tasks, .projects, task.projectID)
            reference(.tasks, .tasks, task.nextID)
            for id in task.waitsFor { reference(.tasks, .tasks, id) }
        }
        for note in draft.notes {
            for taskID in note.relatedTaskIDs { reference(.notes, .tasks, taskID) }
            for id in note.links { reference(.notes, .notes, id) }
        }
        for session in draft.focusHistory {
            reference(.focus, .tasks, session.taskID)
        }
        for question in draft.questions {
            reference(.research, .tasks, question.taskID)
            reference(.research, .notes, question.synthesisID)
            for id in question.sourceIDs { reference(.research, .notes, id) }
        }
        return counts
    }

    /// Writes are insert-only under BEGIN IMMEDIATE. VACUUM INTO cannot run
    /// inside that transaction, so recheck the connection version after backup.
    @discardableResult
    public func merge(sections: Set<ArchiveSection> = Set(ArchiveSection.allCases)) throws -> URL {
        guard counts.contains(where: { sections.contains($0.id) && $0.added > 0 }) else {
            throw DaymarkError("There are no new records in this selection.")
        }
        let stale = DaymarkError("This workspace changed. Open the import again to review the latest counts.")
        guard database.version == version else { throw stale }
        let directory = database.url.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let date = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let backup = directory.appendingPathComponent("Before import \(date) \(id.uuidString.prefix(8)).sqlite")
        try database.backup(to: backup)
        try database.transaction {
            guard database.version == version else { throw stale }
            func insert<T: Record>(_ rows: [T]) throws {
                // Restore source ordering in the recent-first SQLite queries.
                for row in rows.reversed() {
                    guard try database.get(T.self, id: row.id) == nil else { throw stale }
                    try database.save(row)
                }
            }
            if sections.contains(.projects) { try insert(incoming.projects) }
            if sections.contains(.tasks) { try insert(incoming.tasks) }
            if sections.contains(.notes) { try insert(incoming.notes) }
            if sections.contains(.reflections) { try insert(incoming.reflections) }
            if sections.contains(.focus) { try insert(incoming.focusHistory) }
            if sections.contains(.research) { try insert(incoming.questions) }
        }
        return backup
    }
}

public enum ArchiveIO {
    static let maximumBytes = 64 * 1024 * 1024
    static let maximumRecords = 50_000

    public static func export(_ format: ArchiveFormat, from db: Database) throws -> Data {
        guard format != .sqlite else { throw DaymarkError("Use Save backup to create a complete SQLite copy.") }
        var snapshot = try db.transaction { try ArchiveContent(reading: db, tasksOnly: format == .csv) }
        snapshot.focusHistory.removeAll(where: \.active)
        try snapshot.validate()
        let bytes: Data
        if format == .json {
            let encoder = Database.encoder()
            encoder.outputFormatting.insert(.prettyPrinted)
            bytes = try encoder.encode(snapshot)
        } else {
            bytes = try ArchiveCSV.encode(tasks: snapshot.tasks, projects: snapshot.projects)
        }
        guard bytes.count <= maximumBytes else { throw DaymarkError("The export exceeds 64 MB. Use Save backup for this workspace.") }
        return bytes
    }

    public static func preview(file url: URL, format: ArchiveFormat, in db: Database) throws -> ArchivePreview {
        guard url.isFileURL, url.resolvingSymlinksInPath() != db.url.resolvingSymlinksInPath() else {
            throw DaymarkError("Choose a file separate from your working database.")
        }
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, let size = values.fileSize, (1...maximumBytes).contains(size) else {
            throw DaymarkError("Choose a nonempty regular file up to 64 MB.")
        }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let bytes = try input.read(upToCount: maximumBytes + 1) ?? Data()
        guard bytes.count == size else { throw DaymarkError("Could not read the complete file. Check it and try again.") }
        return try preview(bytes, format: format, in: db)
    }

    public static func preview(_ data: Data, format: ArchiveFormat, in db: Database) throws -> ArchivePreview {
        guard !data.isEmpty, data.count <= maximumBytes else {
            throw DaymarkError("Choose a nonempty archive up to 64 MB.")
        }
        let version = db.version
        let local = try db.transaction { try ArchiveContent(reading: db) }
        var ignored = [String]()
        let content: ArchiveContent
        switch format {
        case .json:
            do { content = try archiveDecoder().decode(ArchiveContent.self, from: data) }
            catch { throw DaymarkError("This JSON file has missing or invalid Daymark fields. Check its dates, IDs and record types.") }
        case .csv: content = try ArchiveCSV.decode(data, existing: local, ignored: &ignored)
        case .sqlite: content = try ArchiveBackup.decode(data)
        }
        try content.validate()
        guard db.version == version else { throw DaymarkError("Your workspace changed while reading the file. Try again.") }
        return try ArchivePreview(content, local: local, db: db, version: version, ignored: ignored)
    }
}
