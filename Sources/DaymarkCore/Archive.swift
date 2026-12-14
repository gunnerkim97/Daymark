import Foundation

private extension Project {
    /// A portable project can refer to other portable records. A run belongs
    /// to this Mac. Compare a copy so a local link never becomes a conflict
    /// or gets overwritten when a project comes back.
    var portableProject: Project {
        var copy = self
        copy.sourceRunID = nil
        return copy
    }
}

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
    var taskViews: [TaskViewRule] = []
    var taskTemplates: [TriageTemplate] = []
    var playbooks: [Playbook] = []
    var workingHours: [WorkHours] = []
    var diary: [DiaryEntry] = []
    var briefings: [ArchiveBrief] = []
    var bookmarks: [TaskHandoff] = []
    var habits: [Habit] = []
    var shows: [ShowOrder] = []
    var listening: [ListeningRecording] = []
    var manuscripts: [Manuscript] = []
    var canvases: [CanvasBoard] = []
    var people: [PersonRecord] = []
    var goals: [OutcomeGoal] = []
    var transforms: [TransformRule] = []
    var rehearsal: [RehearsalCard] = []

    init() {}

    /// The original six keys remain required in v1. Older exports predate
    /// the optional planning sections and are interpreted as empty in those areas.
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        format = try box.decode(String.self, forKey: .format)
        version = try box.decode(Int.self, forKey: .version)
        exportedAt = try box.decode(Date.self, forKey: .exportedAt)
        projects = try box.decode([Project].self, forKey: .projects)
        tasks = try box.decode([WorkItem].self, forKey: .tasks)
        notes = try box.decode([Note].self, forKey: .notes)
        reflections = try box.decode([DailyRecord].self, forKey: .reflections)
        focusHistory = try box.decode([FocusSession].self, forKey: .focusHistory)
        questions = try box.decode([ResearchQuestion].self, forKey: .questions)
        taskViews = try box.decodeIfPresent([TaskViewRule].self, forKey: .taskViews) ?? []
        taskTemplates = try box.decodeIfPresent([TriageTemplate].self, forKey: .taskTemplates) ?? []
        playbooks = try box.decodeIfPresent([Playbook].self, forKey: .playbooks) ?? []
        workingHours = try box.decodeIfPresent([WorkHours].self, forKey: .workingHours) ?? []
        diary = try box.decodeIfPresent([DiaryEntry].self, forKey: .diary) ?? []
        briefings = try box.decodeIfPresent([ArchiveBrief].self, forKey: .briefings) ?? []
        transforms = try (box.decodeIfPresent([TransformRule].self, forKey: .transforms) ?? []).map(\.privateCopy)
        rehearsal = try box.decodeIfPresent([RehearsalCard].self, forKey: .rehearsal) ?? []
        manuscripts = try box.decodeIfPresent([Manuscript].self, forKey: .manuscripts) ?? []
        shows = try box.decodeIfPresent([ShowOrder].self, forKey: .shows) ?? []
        people = try box.decodeIfPresent([PersonRecord].self, forKey: .people) ?? []
        habits = try box.decodeIfPresent([Habit].self, forKey: .habits) ?? []
        listening = try box.decodeIfPresent([ListeningRecording].self, forKey: .listening) ?? []
        canvases = try box.decodeIfPresent([CanvasBoard].self, forKey: .canvases) ?? []
        goals = try box.decodeIfPresent([OutcomeGoal].self, forKey: .goals) ?? []
        bookmarks = try box.decodeIfPresent([TaskHandoff].self, forKey: .bookmarks) ?? []
    }

    init(reading db: Database) throws {
        projects = try db.all(Project.self).map(\.portableProject)
        tasks = try db.all(WorkItem.self)
        notes = try db.all(Note.self)
        reflections = try db.all(DailyRecord.self)
        focusHistory = try db.all(FocusSession.self)
        questions = try db.all(ResearchQuestion.self)
        taskViews = try db.all(TaskViewRule.self)
        taskTemplates = try db.all(TriageTemplate.self)
        playbooks = try db.all(Playbook.self)
        workingHours = try db.all(WorkHours.self)
        diary = try db.all(DiaryEntry.self)
        briefings = try db.all(BriefPlan.self).map(ArchiveBrief.init)
        transforms = try db.all(TransformRule.self).map(\.privateCopy)
        rehearsal = try db.all(RehearsalCard.self)
        shows = try db.all(ShowOrder.self)
        manuscripts = try db.all(Manuscript.self)
        people = try db.all(PersonRecord.self)
        habits = try db.all(Habit.self)
        listening = try db.all(ListeningRecording.self)
        canvases = try db.all(CanvasBoard.self)
        goals = try db.all(OutcomeGoal.self)
        bookmarks = try db.all(TaskHandoff.self).map(\.portable)
    }

    var count: Int {
        diary.count + projects.count + tasks.count + notes.count + reflections.count + focusHistory.count + questions.count +
            taskViews.count + taskTemplates.count + playbooks.count + workingHours.count + briefings.count + bookmarks.count + habits.count + people.count + goals.count + canvases.count + rehearsal.count + shows.count + listening.count + transforms.count + manuscripts.count
    }

    var identifiers: [ArchiveSection: Set<UUID>] {
        [.projects: Set(projects.map(\.id)), .tasks: Set(tasks.map(\.id)), .notes: Set(notes.map(\.id)),
         .reflections: Set(reflections.map(\.id)), .focus: Set(focusHistory.map(\.id)), .research: Set(questions.map(\.id)),
         .views: Set(taskViews.map(\.id)), .templates: Set(taskTemplates.map(\.id)),
         .diary: Set(diary.map(\.id)),
         .playbooks: Set(playbooks.map(\.id)), .hours: Set(workingHours.map(\.id)), .briefings: Set(briefings.map(\.id)),
         .listening: Set(listening.map(\.id)),
         .shows: Set(shows.map(\.id)), .manuscripts: Set(manuscripts.map(\.id)),
         .bookmarks: Set(bookmarks.map(\.id)), .habits: Set(habits.map(\.id)), .people: Set(people.map(\.id)), .goals: Set(goals.map(\.id)), .canvases: Set(canvases.map(\.id)),
         .transforms: Set(transforms.map(\.id)),
         .rehearsal: Set(rehearsal.map(\.id))]
    }
}

public enum ArchiveFormat: String, CaseIterable, Sendable {
    case json, csv, sqlite
}

public enum ArchiveSection: String, CaseIterable, Sendable {
    case projects = "Projects", tasks = "Tasks", notes = "Notes", reflections = "Reflections"
    case focus = "Focus history", research = "Research"
    case playbooks = "Agent playbooks"
    case diary = "Diary"
    case views = "Saved views", templates = "Task templates", hours = "Working hours", briefings = "Briefings"
    case bookmarks = "Bookmarks", habits = "Habits", goals = "Goals"
    case shows = "Run of show"
    case listening = "Listening"
    case manuscripts = "Manuscripts"
    case canvases = "Canvases"
    case people = "People"
    case transforms = "Transform rules"
    case rehearsal = "Rehearsal"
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
    public let ignoredRunLinks: Int
    public let reminderCount: Int
    public let ignoredColumns: [String]
    public let samples: [String]
    public var additions: Int { counts.reduce(0) { $0 + $1.added } }

    fileprivate let database: Database
    fileprivate let version: Int64
    fileprivate let incoming: ArchiveContent
    private let references: ArchiveReferences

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

        func compare<T: Identifiable & Equatable>(_ section: ArchiveSection, _ rows: [T], _ saved: [T],
                                additionalConflict: (T) -> Bool = { _ in false },
                                name: (T) -> String) -> [T] where T.ID == UUID {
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

        ignoredRunLinks = source.projects.filter { $0.sourceRunID != nil }.count
            + source.bookmarks.reduce(0) { count, item in count + item.links.filter { $0.target.kind == .run }.count }
        draft.projects = compare(.projects, source.projects.map(\.portableProject), local.projects) { $0.name }
        draft.tasks = compare(.tasks, source.tasks, local.tasks) { $0.title }
        self.reminderCount = draft.tasks.filter { !$0.isDone && $0.reminder != nil }.count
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
        func viewName(_ rule: TaskViewRule) -> String {
            rule.name.folding(options: .caseInsensitive, locale: .current)
        }
        var viewNames = Set((local.taskViews + TaskViewRule.starters).map(viewName))
        draft.taskViews = compare(.views, source.taskViews, local.taskViews, additionalConflict: {
            !viewNames.insert(viewName($0)).inserted
        }) { $0.name }
        draft.taskTemplates = compare(.templates, source.taskTemplates, local.taskTemplates) { $0.name }
        draft.playbooks = compare(.playbooks, source.playbooks, local.playbooks) { $0.title }
        draft.workingHours = compare(.hours, source.workingHours, local.workingHours) { _ in "Weekly schedule" }
        draft.diary = compare(.diary, source.diary, local.diary) { $0.dayKey }
        draft.briefings = compare(.briefings, source.briefings.filter { !$0.empty }, local.briefings) { $0.dayKey }
        var ruleNames = Set(local.transforms.map { $0.name.folding(options: .caseInsensitive, locale: nil) })
        draft.transforms = compare(.transforms, source.transforms, local.transforms, additionalConflict: {
            !ruleNames.insert($0.name.folding(options: .caseInsensitive, locale: nil)).inserted
        }) { $0.name }
        draft.rehearsal = compare(.rehearsal, source.rehearsal, local.rehearsal) { $0.prompt.front }
        draft.manuscripts = compare(.manuscripts, source.manuscripts, local.manuscripts) { $0.draft.title }
        draft.shows = compare(.shows, source.shows, local.shows) { $0.plan.title }
        draft.people = compare(.people, source.people, local.people) { $0.name }
        draft.habits = compare(.habits, source.habits, local.habits) { $0.title }
        draft.listening = compare(.listening, source.listening, local.listening) { $0.title }
        draft.canvases = compare(.canvases, source.canvases, local.canvases) { $0.title }
        draft.goals = compare(.goals, source.goals, local.goals) { $0.title }
        draft.bookmarks = compare(.bookmarks, source.bookmarks.map(\.portable), local.bookmarks) { _ in "Task bookmark" }
        self.samples = draft.tasks.prefix(3).map { String($0.title.prefix(90)) }
        self.incoming = draft
        self.references = ArchiveReferences(draft, existing: localIDs)
        self.counts = counts
        self.conflicts = conflicts
    }

    /// Include available dependencies whenever possible. A deliberate partial
    /// restore can leave historical IDs unresolved until another import.
    public func unresolvedLinks(in sections: Set<ArchiveSection>) -> Int {
        references.unresolvedLinks(in: sections)
    }

    public func missingSections(in sections: Set<ArchiveSection>) -> [ArchiveSection] {
        references.missingSections(in: sections)
    }

    /// Writes are insert-only under BEGIN IMMEDIATE. VACUUM INTO cannot run
    /// inside that transaction, so recheck the connection version after backup.
    @discardableResult
    public func merge(sections: Set<ArchiveSection> = Set(ArchiveSection.allCases),
                      restoreReminders: Bool = true) throws -> URL {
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
            if sections.contains(.tasks) {
                var tasks = incoming.tasks
                if !restoreReminders {
                    for index in tasks.indices where !tasks[index].isDone { tasks[index].reminder = nil }
                }
                try insert(tasks)
            }
            if sections.contains(.notes) { try insert(incoming.notes) }
            if sections.contains(.reflections) { try insert(incoming.reflections) }
            if sections.contains(.focus) { try insert(incoming.focusHistory) }
            if sections.contains(.research) { try insert(incoming.questions) }
            if sections.contains(.views) { try insert(incoming.taskViews) }
            if sections.contains(.templates) { try insert(incoming.taskTemplates) }
            if sections.contains(.playbooks) { try insert(incoming.playbooks) }
            if sections.contains(.hours) { try insert(incoming.workingHours) }
            if sections.contains(.diary) { try insert(incoming.diary) }
            if sections.contains(.briefings) { try insert(incoming.briefings.map { try $0.restored() }) }
            if sections.contains(.transforms) { try insert(incoming.transforms) }
            if sections.contains(.rehearsal) { try insert(incoming.rehearsal) }
            if sections.contains(.manuscripts) { try insert(incoming.manuscripts) }
            if sections.contains(.shows) { try insert(incoming.shows) }
            if sections.contains(.people) { try insert(incoming.people) }
            if sections.contains(.habits) { try insert(incoming.habits) }
            if sections.contains(.listening) { try insert(incoming.listening) }
            if sections.contains(.canvases) { try insert(incoming.canvases) }
            if sections.contains(.goals) { try insert(incoming.goals) }
            if sections.contains(.bookmarks) { try insert(incoming.bookmarks) }
        }
        return backup
    }
}

public enum ArchiveIO {
    static let maximumBytes = 64 * 1024 * 1024
    static let maximumRecords = 50_000

    public static func export(_ format: ArchiveFormat, from db: Database) throws -> Data {
        guard format != .sqlite else { throw DaymarkError("Use Save backup to create a complete SQLite copy.") }
        if format == .json {
            return try workspace(in: db).data()
        }
        return try taskCSV(from: db, includeProjectNames: true)
    }

    /// Keep IDs for round trips, even when the Projects module is turned off.
    public static func taskCSV(from db: Database, includeProjectNames: Bool) throws -> Data {
        let snapshot = try db.transaction {
            var content = ArchiveContent()
            content.tasks = try db.all(WorkItem.self)
            if includeProjectNames {
                let used = Set(content.tasks.compactMap(\.projectID))
                content.projects = try db.all(Project.self).filter { used.contains($0.id) }
            }
            return content
        }
        try snapshot.validate()
        return try ArchiveCSV.encode(tasks: snapshot.tasks, projects: snapshot.projects)
    }

    /// Capture one immutable version before the export sheet opens. A concurrent
    /// worker cannot add new private records between the preview and the write.
    public static func workspace(in db: Database) throws -> ArchiveExport {
        var snapshot = try db.transaction { try ArchiveContent(reading: db) }
        snapshot.focusHistory.removeAll(where: \.active)
        snapshot.briefings.removeAll(where: \.empty)
        return ArchiveExport(snapshot)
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
