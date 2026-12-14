import Foundation

/// A typed projection from an approved record. Conforming modules receive
/// their own data and a writer, never a database or a model connection.
/// Project assignment is resolved by MemorySourceReader before writing.
protocol MemoryModuleAdapter {
    associatedtype Item: Record
    static var provider: MemoryProvider { get }
    static func describe(_ item: Item) -> MemorySourceDescription?
    static func emit(_ item: Item, into output: inout MemoryContribution)
}

struct MemorySourceDescription {
    struct ProjectLink {
        let id: UUID
        let field: String
    }
    let title: String
    let kind: MemoryEntity.Kind
    let date: Date
    var project: ProjectLink?
}

/// Limit ordinary modules to deterministic fields and authored prose.
/// The core owns record identity, scope, revision, origin and trust.
struct MemoryContribution {
    let anchor: MemoryEntity
    private(set) var projection: SourceProjection

    init(_ row: MemorySourceRow, _ description: MemorySourceDescription, parent: Project?) {
        let source = MemoryEntity.record(description.kind, description.title, row.key.id)
        anchor = source
        projection = SourceProjection(row, title: description.title, project: parent?.id, date: description.date)
        if let parent, let link = description.project {
            projection.append(source, "belongs_to", .record(.project, parent.name, parent.id),
                              .semantic, link.field, link.id.uuidString)
        }
    }

    /// Use a record field verbatim as evidence. Formatted display values can
    /// carry a unit or a human-readable label without changing the quotation.
    mutating func field(_ location: String, value: String, predicate: String, object: MemoryEntity,
                        category: MemoryClass = .semantic, subject: MemoryEntity? = nil) {
        projection.append(subject ?? anchor, predicate, object, category, location, value)
    }

    mutating func passage(_ location: String, text: String, category: MemoryClass) {
        projection.read(text, anchor: anchor, field: location, category: category)
    }
}

enum ReflectionMemory: MemoryModuleAdapter {
    static let provider = MemoryProvider.reflections
    static func describe(_ item: DailyRecord) -> MemorySourceDescription? {
        .init(title: "Review " + DiaryDay.key(item.day), kind: .event, date: item.day)
    }
    static func emit(_ item: DailyRecord, into output: inout MemoryContribution) {
        output.passage("win", text: item.win, category: .episodic)
        output.passage("next", text: item.next, category: .prospective)
    }
}

enum PlaybookMemory: MemoryModuleAdapter {
    static let provider = MemoryProvider.playbooks
    static func describe(_ item: Playbook) -> MemorySourceDescription? {
        .init(title: item.title, kind: .process, date: .distantPast)
    }
    static func emit(_ item: Playbook, into output: inout MemoryContribution) {
        output.passage("body", text: item.body, category: .procedural)
    }
}
