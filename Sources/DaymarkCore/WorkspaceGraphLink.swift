import Foundation

/// UUIDs are scoped to a record kind in Daymark's store. A project and a
/// task imported with the same UUID are two different vertices.
public struct WorkReference: Hashable, Codable, Sendable {
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case project, task, note, question, run, routine
        public var label: String {
            switch self {
            case .question: return "Research"
            case .run: return "Agent run"
            default: return rawValue.capitalized
            }
        }
        var target: DaymarkLink.Kind {
            switch self {
            case .task: return .task
            case .project: return .project
            case .note: return .note
            case .question: return .question
            case .run: return .run
            case .routine: return .routine
            }
        }
    }
    public let kind: Kind
    public let id: UUID
    public init(_ kind: Kind, _ id: UUID) {
        self.kind = kind
        self.id = id
    }
    public var link: DaymarkLink { .record(kind.target, id) }
    public var address: String { link.address }
}

public struct WorkVertex: Hashable, Encodable, Identifiable, Sendable {
    public let id: WorkReference
    public let title: String
    public let detail: String
    public let date: Date?
    public var kind: WorkReference.Kind { id.kind }
}

public struct WorkEdge: Hashable, Encodable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case member, prerequisite, successor, projectPlan, attached, action, link, reference, cites, replaces
        case question, source, answer, assigned, includes, followUp, routineTask, digest, invocation
        public var forward: String { labels.0 }
        public var reverse: String { labels.1 }
        private var labels: (String, String) {
            switch self {
            case .member: return ("In project", "Contains task")
            case .prerequisite: return ("Waits for", "Needed by")
            case .successor: return ("Repeats as", "Repeats from")
            case .projectPlan: return ("Planned from", "Planned project")
            case .attached: return ("Attached to", "Has note")
            case .action: return ("Follow-up task", "From meeting")
            case .link: return ("Links to", "Linked from")
            case .reference: return ("Mentions", "Mentioned by")
            case .cites: return ("Cites", "Cited by")
            case .replaces: return ("Revises", "Revised by")
            case .question: return ("Research for", "Research question")
            case .source: return ("Reads from", "Source for")
            case .answer: return ("Saved answer", "Answers")
            case .assigned: return ("Working on", "Agent run")
            case .includes: return ("Used note", "Used by run")
            case .followUp: return ("Reply to", "Follow-up run")
            case .routineTask: return ("Scheduled for", "Has routine")
            case .digest: return ("Saved digest", "From routine")
            case .invocation: return ("Started run", "Run by routine")
            }
        }
    }
    public let from: WorkReference
    public let to: WorkReference
    public let relation: Kind
    public func label(from source: WorkReference) -> String {
        from == source ? relation.forward : relation.reverse
    }
}

public struct WorkNeighbor: Identifiable, Equatable, Sendable {
    public let vertex: WorkVertex
    /// Relationships between this item and the starting item. The stored
    /// direction is preserved for both forward links and backlinks.
    public let edges: [WorkEdge]
    public var id: WorkReference { vertex.id }
    public var labels: [String] {
        edges.map { $0.from == vertex.id ? $0.relation.reverse : $0.relation.forward }
    }
}

public struct WorkRoute: Equatable, Sendable {
    public let vertices: [WorkVertex]
    public let steps: [WorkEdge]
    public var count: Int { steps.count }
}
