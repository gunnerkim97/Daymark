import Foundation

/// Omit generated IDs and creation instants from the reviewed description.
/// A repeated preview with identical inputs must produce the same digest.
public struct BatchRow: Identifiable, Encodable, Equatable, Sendable {
    public var id: Int { line }
    public let line: Int
    public let source: String
    public let shortcuts: Bool
    public let parsed: Bool
    public let defaultProjectID: UUID?
    public let namedProject: String?
    public let title: String
    @CivilDay public private(set) var day: Date?
    @CivilDay public private(set) var deadline: Date?
    public let repetition: Repetition
    public let minute: Int?
    public let duration: Int
    public let priority: Int
    public let tags: [String]
    public let projectID: UUID?
    public let projectName: String?
    public let steps: [BatchStep]
    public let checked: Bool
    public let matches: Int
    public let duplicate: String?
    public let problem: String?
    public let selected: Bool

    fileprivate func task(at now: Date) -> WorkItem {
        var task = WorkItem(title: title)
        task.createdAt = now
        task.day = day
        task.deadline = deadline
        task.repetition = repetition
        task.minute = minute
        task.duration = duration
        task.priority = priority
        task.tags = tags
        task.projectID = projectID
        task.steps = steps.map {
            var step = Step(title: $0.title)
            step.isDone = $0.isDone
            return step
        }
        return task
    }
}

public struct BatchPlan: Sendable {
    public let rows: [BatchRow]
    fileprivate let source: [BatchSource]
    fileprivate let index: BatchIndex
    fileprivate let reviewedAt: Date

    fileprivate init(_ source: [BatchSource], index: BatchIndex, now: Date) {
        self.source = source
        self.index = index
        self.rows = index.preview(source, now: now)
        self.reviewedAt = now
    }

    /// An edit can change a later duplicate warning offscreen. Do not
    /// silently add that previously skipped row to the person's choices.
    /// A new conflict always requires the person to opt back in.
    public func preservingSelection(_ selected: Set<Int>, from previous: BatchPlan,
                                    editing line: Int? = nil) -> Set<Int> {
        let old = Dictionary(uniqueKeysWithValues: previous.rows.map { ($0.line, $0) })
        return Set(rows.compactMap { row in
            guard row.problem == nil, let before = old[row.line] else { return nil }
            if line == row.line, !before.selected, row.selected { return row.line }
            guard selected.contains(row.line),
                  row.duplicate == nil || row.duplicate == before.duplicate,
                  row.matches <= before.matches, !row.checked || before.checked else { return nil }
            return row.line
        })
    }

    /// Rebuild the duplicate warnings in source order against the same
    /// workspace snapshot. Dates stay anchored to the original review.
    public func editing(line: Int, title: String, shortcuts: Bool, projectID: UUID?,
                        checklist: String? = nil) throws -> BatchPlan {
        var draft = source
        guard let i = draft.firstIndex(where: { $0.line == line }) else {
            throw DaymarkError("Choose a task in the preview.")
        }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        try BatchSource.validate(clean, line: line)
        draft[i].title = clean
        draft[i].shortcuts = shortcuts
        draft[i].projectID = projectID
        if let checklist {
            guard checklist.utf8.count <= 524_288 else { throw DaymarkError("Paste at most 512 KB at once.") }
            draft[i].steps = try checklist.split(whereSeparator: \.isNewline).compactMap { raw in
                let trim = raw.drop(while: \.isWhitespace)
                guard !trim.isEmpty else { return nil }
                let (title, checked) = BatchSource.stripMarker(trim)
                try BatchSource.validate(title, line: line)
                return BatchStep(title: title, isDone: checked)
            }
        }
        try BatchSource.validate(draft)
        return BatchPlan(draft, index: index, now: reviewedAt)
    }
}

public struct BatchCapture: Sendable {
    public let database: Database

    public init(database: Database) { self.database = database }

    public func preview(_ text: String, projectID: UUID? = nil, shortcuts: Bool = true,
                        now: Date = Date()) throws -> BatchPlan {
        let source = try BatchSource.read(text, projectID: projectID, shortcuts: shortcuts)
        let index = try BatchIndex(database)
        if let projectID, index.projects[projectID] == nil {
            throw DaymarkError("Choose an active project or leave this list unassigned.")
        }
        return BatchPlan(source, index: index, now: now)
    }

    /// A table already has stable record numbers. Preserve them and treat each
    /// title literally, including leading checkboxes, dates and project markers.
    public func previewTitles(_ values: [Int: String], projectID: UUID? = nil, now: Date = Date()) throws -> BatchPlan {
        guard (1...200).contains(values.count), values.keys.allSatisfy({ $0 > 0 }) else {
            throw DaymarkError("Choose up to 200 numbered records.")
        }
        let source = try values.sorted { $0.key < $1.key }.map { line, raw -> BatchSource in
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            try BatchSource.validate(value, line: line)
            return BatchSource(line: line, title: value, checked: false, shortcuts: false, projectID: projectID)
        }
        try BatchSource.validate(source)
        let index = try BatchIndex(database)
        if let projectID, index.projects[projectID] == nil {
            throw DaymarkError("Choose an active project or leave the results unassigned.")
        }
        return BatchPlan(source, index: index, now: now)
    }

    public func refresh(_ plan: BatchPlan, now: Date = Date()) throws -> BatchPlan {
        try BatchPlan(plan.source, index: BatchIndex(database), now: now)
    }

    /// Supplying explicit source lines allows deliberate duplicates and
    /// reopens checked rows as fresh tasks. It never edits matching records.
    @discardableResult
    public func apply(_ plan: BatchPlan, lines: Set<Int>? = nil, now: Date = Date()) throws -> Triage.Creation {
        let selected = lines ?? Set(plan.rows.filter(\.selected).map(\.line))
        let rows = plan.rows.filter { selected.contains($0.line) }
        guard !rows.isEmpty, rows.count == selected.count else {
            throw DaymarkError("Choose one or more task lines from the preview.")
        }
        if let issue = rows.first(where: { $0.problem != nil }) {
            throw DaymarkError("Edit or skip line \(issue.line) before adding these tasks.")
        }
        return try database.transaction {
            let latest = try refresh(plan, now: now)
            guard latest.rows == plan.rows else {
                throw DaymarkError("A project, date or matching task changed. Refresh the list to review it again.")
            }
            let tasks = rows.map { $0.task(at: now) }
            // SQLite reads newest records first. Preserve the pasted order.
            for task in tasks.reversed() { try database.storeTask(task) }
            return Triage.Creation(tasks: tasks, newProject: nil)
        }
    }
}

private struct BatchKey: Hashable, Sendable {
    let title: String
    let day: Date?
    let minute: Int?
    let project: UUID?

    init(_ task: WorkItem) {
        title = captureComparisonKey(task.title)
        day = task.day.map(Calendar.current.startOfDay(for:))
        minute = task.minute
        project = task.projectID
    }
}

private struct BatchIndex: Sendable {
    let matches: [BatchKey: Int]
    let projects: [UUID: String]
    let names: [String: [UUID]]

    init(_ db: Database) throws {
        let active = try db.all(Project.self).filter { !$0.archived }
        projects = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0.name) })
        names = Dictionary(grouping: active, by: { captureComparisonKey($0.name) }).mapValues { $0.map(\.id) }
        matches = try db.all(WorkItem.self).reduce(into: [:]) { counts, task in
            if !task.isDone { counts[BatchKey(task), default: 0] += 1 }
        }
    }

    func preview(_ input: [BatchSource], now: Date) -> [BatchRow] {
        var seen = [BatchKey: Int]()
        return input.map { item in
            let capture = item.shortcuts ? TaskCapture(item.title, now: now) : nil
            var task = capture?.task ?? WorkItem(title: item.title)
            var problem = capture?.problem()
            if let name = capture?.projectName {
                let available = names[captureComparisonKey(name)] ?? []
                task.projectID = available.count == 1 ? available.first : nil
                if available.isEmpty { problem = "No active project matches +\(name)" }
                if available.count > 1 { problem = "Several projects match +\(name)" }
            } else {
                task.projectID = item.projectID
                if let id = item.projectID, projects[id] == nil { problem = "Choose an active project" }
            }
            let key = BatchKey(task)
            let existing = matches[key] ?? 0
            let duplicate: String?
            if existing > 0 {
                duplicate = existing == 1 ? "Matches an open task" : "Matches \(existing) open tasks"
            } else if let earlier = seen[key] {
                duplicate = "Matches line \(earlier)"
            } else {
                duplicate = nil
            }
            let selected = !item.checked && problem == nil && duplicate == nil
            if selected { seen[key] = item.line }
            return BatchRow(line: item.line, source: item.title, shortcuts: item.shortcuts, parsed: capture?.parsed ?? false,
                            defaultProjectID: item.projectID, namedProject: capture?.projectName, title: task.title,
                            day: CivilDay(wrappedValue: task.day), deadline: CivilDay(wrappedValue: task.deadline),
                            repetition: task.repetition, minute: task.minute, duration: task.duration, priority: task.priority,
                            tags: task.tags, projectID: task.projectID, projectName: task.projectID.flatMap { projects[$0] },
                            steps: item.steps, checked: item.checked, matches: existing, duplicate: duplicate,
                            problem: problem, selected: selected)
        }
    }
}
