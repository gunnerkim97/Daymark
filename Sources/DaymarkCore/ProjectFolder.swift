import Foundation

/// A human-readable snapshot of chosen projects. No file paths are read from
/// the workspace. Each preparation step keeps the same immutable source data.
public struct ProjectFolder: Sendable, Identifiable {
    public struct Group: Sendable, Identifiable {
        public var id: UUID? { project?.id }
        public var title: String { project?.name ?? "Tasks without a project" }
        public var color: String? { project?.tint }
        public var openCount: Int { open.count }
        public var completedCount: Int { completed.count }
        let project: Project?
        let open: [WorkItem]
        let completed: [WorkItem]
    }

    public let id = UUID()
    public let capturedAt: Date
    public let groups: [Group]
    private let linked: [(Note, [UUID], DecisionRecord.State?)]

    public init(in db: Database, includeLibrary: Bool) throws {
        capturedAt = Date()
        let (projects, tasks, notes) = try db.transaction {
            let active = try db.all(Project.self).filter { !$0.archived }
            let items = try db.all(WorkItem.self)
            let library = includeLibrary ? try db.all(Note.self) : []
            return (active, items, library)
        }
        let byProject = Dictionary(grouping: tasks, by: \.projectID)
        func group(_ project: Project?) -> Group {
            let items = byProject[project?.id] ?? []
            return Group(project: project,
                         open: items.filter { !$0.isDone }.sorted(by: WorkItem.plannedOrder),
                         completed: items.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) })
        }
        var rows = projects.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }.map { group($0) }
        if byProject[nil] != nil { rows.append(group(nil)) }
        groups = rows
        let decisions = DecisionIndex(notes: notes)
        linked = notes.compactMap { note in
            let ids = note.relatedTaskIDs
            return ids.isEmpty ? nil : (note, ids, note.decision == nil ? nil : decisions.state(of: note))
        }
    }

    /// No backlinks, shared tags, matching titles or other graph suggestions
    /// are followed. A linked meeting can mention tasks in other projects,
    /// so the person reviews and accepts each included note explicitly.
    public func review(projects ids: Set<UUID?>, completed: Bool = false,
                       taskNotes: Bool = false) throws -> ProjectFolderReview {
        let selected = groups.filter { ids.contains($0.id) }
        guard !selected.isEmpty, selected.count == ids.count else {
            throw DaymarkError("Choose at least one available project.")
        }
        let ready: [Group] = selected.compactMap { group in
            if completed { return group }
            guard group.project != nil || !group.open.isEmpty else { return nil }
            return Group(project: group.project, open: group.open, completed: [])
        }
        guard !ready.isEmpty else {
            throw DaymarkError("Include completed tasks or choose a project with open work.")
        }
        var included = [UUID: ProjectFolderReview.TaskLink]()
        for (index, group) in ready.enumerated() {
            for task in group.open + group.completed {
                included[task.id] = .init(id: task.id, title: task.title, project: group.title, page: index + 1)
            }
        }
        let options = linked.compactMap { note, ids, state -> ProjectFolderReview.LinkedNote? in
            let matches = ids.compactMap { included[$0] }
            guard !matches.isEmpty else { return nil }
            return ProjectFolderReview.LinkedNote(note: note, links: matches,
                                                  shared: matches.count < ids.count, decisionState: state)
        }
        return ProjectFolderReview(capturedAt: capturedAt, groups: ready, taskCount: included.count,
                                   withCompleted: completed, withTaskNotes: taskNotes, notes: options)
    }
}

public struct ProjectFolderReview: Sendable, Identifiable {
    struct TaskLink: Sendable {
        let id: UUID
        let title: String
        let project: String
        let page: Int
    }

    public struct LinkedNote: Sendable, Identifiable {
        public var id: UUID { note.id }
        public var title: String { note.title }
        public var taskCount: Int { links.count }
        public var firstTask: String { links.first?.title ?? "" }
        let note: Note
        let links: [TaskLink]
        public let shared: Bool
        public let decisionState: DecisionRecord.State?
    }

    public let id = UUID()
    public let capturedAt: Date
    public let groups: [ProjectFolder.Group]
    public let taskCount: Int
    public let withCompleted: Bool
    public let withTaskNotes: Bool
    public let notes: [LinkedNote]

    public func markdown(for note: LinkedNote) -> String {
        ProjectFolderWriter.noteText(note)
    }

    public func markdown(for group: ProjectFolder.Group, including ids: Set<UUID> = []) throws -> String {
        try writer(including: ids).preview(group.id)
    }

    /// Create the entire collection privately before exposing its index.
    /// An existing export is never edited, even if the same preview is reused.
    public func write(to parent: URL, including ids: Set<UUID> = []) throws -> URL {
        guard parent.isFileURL, try parent.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw DaymarkError("Choose a folder to contain the exported project files.")
        }
        return try writer(including: ids).write(to: parent)
    }

    private func writer(including ids: Set<UUID>) throws -> ProjectFolderWriter {
        let selected = notes.filter { ids.contains($0.id) }
        guard selected.count == ids.count else {
            throw DaymarkError("Review the available linked notes before saving.")
        }
        return try ProjectFolderWriter(plan: self, selectedNotes: selected)
    }
}
