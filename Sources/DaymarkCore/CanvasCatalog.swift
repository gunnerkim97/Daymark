import Foundation

/// Bounded facts for a live card. Do not pull private bodies into a board,
/// a catalog search result, shared layout or tooltip.
public struct CanvasRecord: Sendable, Identifiable {
    public let id: WorkReference
    public let title: String
    public let status: String
    public var date: Date?
    public var minutes: Int?
    public var completed: Bool?
    public var count: Int?
    public var total: Int?
    public var topic: String?

    private static func heading(_ text: String) -> String {
        let name = text.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return name.isEmpty ? "Untitled" : name
    }

    public init(_ task: WorkItem) {
        id = .init(.task, task.id)
        title = Self.heading(task.title)
        status = task.progressLabel
        date = task.day
        minutes = task.duration
        completed = task.isDone
        if !task.steps.isEmpty {
            count = task.steps.lazy.filter(\.isDone).count
            total = task.steps.count
        }
    }

    public init(_ project: Project) {
        id = .init(.project, project.id)
        title = Self.heading(project.name)
        status = project.archived ? "Archived" : "Active"
        if let list = project.milestones, !list.isEmpty {
            count = list.lazy.filter(\.isDone).count
            total = list.count
        }
    }

    public init(_ note: Note) {
        id = .init(.note, note.id)
        title = Self.heading(note.title)
        status = note.decision != nil ? "Decision" : note.meeting != nil ? "Meeting" : "Updated"
        date = note.updatedAt
        topic = note.tags.first.map { String($0.prefix(60)) }
    }

    public init(_ question: ResearchQuestion) {
        id = .init(.question, question.id)
        title = Self.heading(question.title)
        status = question.synthesisID == nil ? "Sources" : "Answer saved"
        total = question.sourceIDs.count
        count = question.sourceIDs.lazy.filter { question.reviewedIDs.contains($0) }.count
    }
}

public struct CanvasCatalog: Sendable {
    public let records: [WorkReference: CanvasRecord]
    public init(cards: [CanvasBoard.Card], tasks: [WorkItem], projects: [Project],
                notes: [Note], questions: [ResearchQuestion]) {
        let wanted = Set(cards.compactMap(\.reference))
        var found: [WorkReference: CanvasRecord] = [:]
        func include<T: Record>(_ kind: WorkReference.Kind, _ items: [T], _ project: (T) -> CanvasRecord) {
            let ids = Set(wanted.lazy.filter { $0.kind == kind }.map(\.id))
            guard !ids.isEmpty else { return }
            for item in items where ids.contains(item.id) {
                let record = project(item)
                found[record.id] = record
            }
        }
        include(.task, tasks, CanvasRecord.init)
        include(.note, notes, CanvasRecord.init)
        include(.project, projects, CanvasRecord.init)
        include(.question, questions, CanvasRecord.init)
        records = found
    }

    /// Resolve just the requested references for a CLI read. A record
    /// removed since the board was authored returns a missing link.
    public static func record(for ref: WorkReference, in db: Database) throws -> CanvasRecord? {
        switch ref.kind {
        case .task: return try db.get(WorkItem.self, id: ref.id).map(CanvasRecord.init)
        case .note: return try db.get(Note.self, id: ref.id).map(CanvasRecord.init)
        case .project: return try db.get(Project.self, id: ref.id).map(CanvasRecord.init)
        case .question: return try db.get(ResearchQuestion.self, id: ref.id).map(CanvasRecord.init)
        default: return nil
        }
    }
}
