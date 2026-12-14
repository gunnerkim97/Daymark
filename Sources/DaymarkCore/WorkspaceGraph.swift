import Foundation

/// A typed, read-only projection of authored relationships. Construct it once
/// per input snapshot. Do not connect items merely because their titles,
/// tags, authors or timestamps happen to coincide.
public struct WorkspaceGraph: Sendable {
    public let vertices: [WorkReference: WorkVertex]
    public let count: Int
    private let adjacent: [WorkReference: [WorkNeighbor]]
    private let ordered: [WorkVertex]

    public struct Input: Sendable {
        public let tasks: [WorkItem]
        public let projects: [Project]
        public let notes: [Note]
        public let questions: [ResearchQuestion]
        public let agents: [AgentRun]
        public let routines: [Routine]
        public let attempts: [RoutineRun]

        public init(tasks: [WorkItem] = [], projects: [Project] = [], notes: [Note] = [],
                    questions: [ResearchQuestion] = [], agents: [AgentRun] = [], routines: [Routine] = [],
                    attempts: [RoutineRun] = []) {
            self.tasks = tasks
            self.projects = projects
            self.notes = notes
            self.questions = questions
            self.agents = agents
            self.routines = routines
            self.attempts = attempts
        }

        public static func read(from db: Database) throws -> Self {
            try db.transaction {
                try Input(tasks: db.all(WorkItem.self), projects: db.all(Project.self), notes: db.all(Note.self),
                          questions: db.all(ResearchQuestion.self), agents: db.all(AgentRun.self),
                          routines: db.all(Routine.self), attempts: db.all(RoutineRun.self))
            }
        }
    }

    public init(_ input: Input) {
        var nodes = [WorkReference: WorkVertex]()
        var edges = Set<WorkEdge>()
        func add(_ kind: WorkReference.Kind, _ id: UUID, _ title: String, _ detail: String, _ date: Date?) -> WorkReference {
            let ref = WorkReference(kind, id)
            nodes[ref] = WorkVertex(id: ref, title: Self.short(title), detail: Self.short(detail, 64), date: date)
            return ref
        }
        func link(_ ref: WorkReference, _ relation: WorkEdge.Kind, _ kind: WorkReference.Kind, _ id: UUID?) {
            guard let id else { return }
            let target = WorkReference(kind, id)
            guard ref != target else { return }
            edges.insert(WorkEdge(from: ref, to: target, relation: relation))
        }
        for item in input.projects {
            let ref = add(.project, item.id, item.name, item.archived ? "Archived" : "Active", item.createdAt)
            link(ref, .projectPlan, .run, item.sourceRunID)
        }
        for item in input.tasks {
            let ref = add(.task, item.id, item.title, item.isDone ? "Completed" : item.progress.label, item.completedAt ?? item.createdAt)
            link(ref, .member, .project, item.projectID)
            link(ref, .successor, .task, item.nextID)
            for earlier in item.waitsFor { link(ref, .prerequisite, .task, earlier) }
        }
        let library = LibraryIndex(notes: input.notes)
        let log = DecisionIndex(notes: input.notes)
        for item in library.notes {
            let ref = add(.note, item.id, item.title, log.contextLabel(item) ?? item.origin, item.updatedAt)
            link(ref, .attached, .task, item.taskID)
            if let meeting = item.displayMeeting {
                for follow in meeting.actions { link(ref, .action, .task, follow.taskID) }
                if let prep = meeting.preparation {
                    link(ref, .attached, .project, prep.projectID)
                    for id in prep.taskIDs { link(ref, .attached, .task, id) }
                }
            }
            let evidence = Set(item.decision?.sources.map(\.id) ?? [])
            let explicit = Set(item.links)
            for destination in library.targets(of: item.id).union(evidence) {
                if evidence.contains(destination) { link(ref, .cites, .note, destination) }
                else if destination != item.decision?.previousID {
                    link(ref, explicit.contains(destination) ? .link : .reference, .note, destination)
                }
            }
            link(ref, .replaces, .note, item.decision?.previousID)
        }
        for item in input.questions {
            let ref = add(.question, item.id, item.title, item.synthesisID == nil ? "Research" : "Answer saved", item.updatedAt)
            link(ref, .question, .task, item.taskID)
            for id in item.sourceIDs { link(ref, .source, .note, id) }
            link(ref, .answer, .note, item.synthesisID)
        }
        for item in input.agents {
            let ref = add(.run, item.id, item.title, item.status.label, item.updatedAt)
            link(ref, .assigned, .task, item.taskID)
            link(ref, .followUp, .run, item.parentRunID)
            for id in item.noteIDs { link(ref, .includes, .note, id) }
        }
        for item in input.routines {
            let ref = add(.routine, item.id, item.title, item.action.title, item.lastRun)
            link(ref, .routineTask, .task, item.taskID)
        }
        for run in input.attempts {
            let owner = WorkReference(.routine, run.routineID)
            link(owner, .digest, .note, run.noteID)
            link(owner, .invocation, .run, run.agentRunID)
        }

        var groups = [WorkReference: [WorkReference: [WorkEdge]]]()
        var total = 0
        for edge in edges where nodes[edge.from] != nil && nodes[edge.to] != nil {
            groups[edge.from, default: [:]][edge.to, default: []].append(edge)
            groups[edge.to, default: [:]][edge.from, default: []].append(edge)
            total += 1
        }
        count = total
        vertices = nodes
        ordered = nodes.values.sorted(by: Self.recent)
        adjacent = groups.mapValues { destinations in
            destinations.compactMap { key, values -> WorkNeighbor? in
                guard let node = nodes[key] else { return nil }
                let relations = values.sorted { a, b in
                    if a.relation != b.relation { return a.relation.rawValue < b.relation.rawValue }
                    return a.from != key && b.from == key
                }
                return WorkNeighbor(vertex: node, edges: relations)
            }.sorted { Self.recent($0.vertex, $1.vertex) }
        }
    }

    private static func short(_ value: String, _ cap: Int = 240) -> String {
        let line = value.prefix(cap + 1).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > cap ? String(line.prefix(cap - 1)) + "…" : line
    }

    private static func recent(_ a: WorkVertex, _ b: WorkVertex) -> Bool {
        if a.date != b.date { return (a.date ?? .distantPast) > (b.date ?? .distantPast) }
        if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
        if a.title != b.title { return a.title < b.title }
        return a.id.id.uuidString < b.id.id.uuidString
    }

    public func neighbors(of ref: WorkReference) -> [WorkNeighbor] { adjacent[ref] ?? [] }
    public func degree(of ref: WorkReference) -> Int { adjacent[ref]?.count ?? 0 }

    public func search(_ query: String = "", kind: WorkReference.Kind? = nil,
                       connected: Bool = false, limit: Int? = nil) -> [WorkVertex] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit != 0 else { return [] }
        var result = [WorkVertex]()
        for node in ordered {
            if let kind, node.kind != kind { continue }
            if connected, adjacent[node.id] == nil { continue }
            guard term.isEmpty || node.title.localizedStandardContains(term) else { continue }
            result.append(node)
            if let limit, result.count >= limit { break }
        }
        return result
    }

    /// Breadth-first traversal with a stable ordering. Reverse walks preserve
    /// evidence direction. Missing or disabled nodes cannot act as bridges.
    public func route(from start: WorkReference, to end: WorkReference, hops: Int = 8,
                      using kinds: Set<WorkReference.Kind>? = nil) -> WorkRoute? {
        guard let first = vertices[start], vertices[end] != nil,
              (0...16).contains(hops) else { return nil }
        if start == end { return WorkRoute(vertices: [first], steps: []) }
        var parent = [WorkReference: (WorkReference, WorkEdge)]()
        var layer = [start]
        for _ in 0..<hops {
            var next = [WorkReference]()
            for node in layer {
                for neighbor in neighbors(of: node) {
                    let ref = neighbor.id
                    if ref == start || parent[ref] != nil { continue }
                    if ref != end, let kinds, !kinds.contains(ref.kind) { continue }
                    guard let edge = neighbor.edges.first else { continue }
                    parent[ref] = (node, edge)
                    if ref == end {
                        var reversed = [WorkVertex]()
                        var steps = [WorkEdge]()
                        var current = ref
                        while let (previous, step) = parent[current], let vertex = vertices[current] {
                            reversed.append(vertex)
                            steps.append(step)
                            current = previous
                        }
                        return WorkRoute(vertices: [first] + reversed.reversed(), steps: Array(steps.reversed()))
                    }
                    next.append(ref)
                }
            }
            if next.isEmpty { return nil }
            layer = next
        }
        return nil
    }
}
