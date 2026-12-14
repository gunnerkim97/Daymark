import Foundation

/// Every source adapter must name a stable kind and a desktop module. Only
/// opted-in kinds are considered, even for callers that can read SQLite.
public enum MemoryProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case projects, tasks, library, research, decisions, meetings, focus, reflections
    case plans, routines, playbooks, sessions, diary, documents, statements, goals

    public var id: String { rawValue }
    public var label: String {
        switch self {
        case .projects: "Projects"
        case .tasks: "Tasks"
        case .library: "Library notes"
        case .research: "Research questions"
        case .decisions: "Decisions"
        case .meetings: "Meetings"
        case .focus: "Focus sessions"
        case .reflections: "Review reflections"
        case .plans: "Daily priorities"
        case .routines: "Routine activity"
        case .playbooks: "Playbooks"
        case .sessions: "Selected agent runs"
        case .diary: "Selected diary entries"
        case .documents: "Imported files"
        case .statements: "Memory entries"
        case .goals: "Goal plans"
        }
    }

    public var requiredModule: String {
        switch self {
        case .meetings, .decisions: "library"
        case .reflections: "review"
        case .sessions, .playbooks: "agents"
        case .plans: "briefing"
        case .documents, .statements: "memory"
        default: rawValue
        }
    }

    public var individual: Bool { self == .sessions || self == .diary }
    var sources: [String] {
        switch self {
        case .projects: [Project.kind]
        case .tasks: [WorkItem.kind]
        case .library, .decisions, .meetings: [Note.kind]
        case .research: [ResearchQuestion.kind]
        case .focus: [FocusSession.kind]
        case .reflections: [DailyRecord.kind]
        case .plans: [BriefPlan.kind]
        case .routines: [Routine.kind, RoutineRun.kind]
        case .playbooks: [Playbook.kind]
        case .sessions: [AgentRun.kind]
        case .diary: ["diaryEntry"]
        case .documents: [MemoryFile.kind]
        case .statements: [MemoryEntry.kind]
        case .goals: [OutcomeGoal.kind]
        }
    }
}

/// A saved selection grants access to one revision. Later edits to private
/// material have to be selected again.
public struct MemoryPermission: Equatable, Sendable, Codable, Identifiable {
    public let source: MemorySourceKey
    public let revision: String
    /// Task assignment lives outside the run. A grant made before this field
    /// existed cannot establish which project was authorized at the time.
    let projectBinding: String?
    public var id: String { source.key }
    public init(source: MemorySourceKey, revision: String) {
        self.init(source: source, revision: revision, projectBinding: nil)
    }
    init(source: MemorySourceKey, revision: String, projectBinding: String?) {
        self.source = source
        self.revision = revision
        self.projectBinding = projectBinding
    }
    static func binding(_ project: UUID?) -> String {
        MemoryKey.make("g", "run-assignment", project?.uuidString ?? "unassigned")
    }
}

public struct MemoryPolicy: Record {
    public static let kind = "memoryPolicy"
    public static let singleton = UUID(uuidString: "00000000-0000-4000-8000-000000000029")!
    public let id: UUID
    public var enabled = false
    public var providers: Set<MemoryProvider> = []
    public var exclusions = Set<MemorySourceKey>()
    public var approved = [MemoryPermission]()
    public var allowTools = false
    public var toolProjectID: UUID?
    public var allowProposals = false
    public var autoBrief = false
    public var offerConsolidation = false
    public var budget = MemoryBudget.normal
    public var revision = UUID()
    public var embedding = MemoryEmbeddingSettings()
    public var indexOnLoopback = false
    public init() { id = Self.singleton }
    public static func current(_ db: Database) throws -> Self {
        try db.get(Self.self, id: singleton) ?? Self()
    }

    public func allow(_ selected: MemoryPermission) -> MemoryPolicy {
        var draft = self
        draft.exclusions.remove(selected.source)
        draft.approved.removeAll { $0.source == selected.source }
        draft.approved.append(selected)
        return draft
    }
    public func excluding(_ key: MemorySourceKey) -> MemoryPolicy {
        var draft = self
        draft.approved.removeAll { $0.source == key }
        draft.exclusions.insert(key)
        return draft
    }
}

public enum MemoryAccess: Sendable, Equatable {
    case desktop
    case tools
    case assistant
}

struct MemoryScope: Sendable {
    private struct Switches: Record {
        static let kind = "preferences"
        let id: UUID
        let disabled: [String]
    }

    let policy: MemoryPolicy
    let providers: Set<MemoryProvider>
    private let grants: [String: MemoryPermission]
    let agentsEnabled: Bool
    let toolProjectID: UUID?
    func selected(_ project: UUID?) throws -> UUID? {
        guard let restriction = toolProjectID else { return project }
        guard project == nil || project == restriction else {
            throw DaymarkError("This project is outside the permitted memory scope.")
        }
        return restriction
    }
    let sourceKinds: Set<String>

    /// A preview is a desktop-only read of one prospective revision. It
    /// must never be used to create a catalog or persist an authorization.
    init(_ db: Database, access: MemoryAccess, previewing permission: MemoryPermission? = nil) throws {
        var value = try MemoryPolicy.current(db)
        if let permission {
            guard access == .desktop, try db.memoryPermission(for: permission.source) == permission else {
                throw DaymarkError("The source or its project changed. Choose it again.")
            }
            value = value.allow(permission)
        }
        let disabled = Set(try db.all(Switches.self, limit: 1).first?.disabled ?? [])
        guard value.enabled, !disabled.contains("memory") else {
            throw DaymarkError("Memory is off. Enable it on this Mac and choose sources.")
        }
        if access == .tools && !value.allowTools {
            throw DaymarkError("Memory tools are off. Review access in Memory on this Mac.")
        }
        if access == .assistant && (!value.autoBrief || disabled.contains("agents")) {
            throw DaymarkError("Automatic memory briefings are off.")
        }
        policy = value
        toolProjectID = access == .tools ? value.toolProjectID : nil
        agentsEnabled = !disabled.contains("agents")
        providers = Set(value.providers.filter { !disabled.contains($0.requiredModule) })
        sourceKinds = Set(providers.flatMap(\.sources))
        grants = Dictionary(value.approved.map { ($0.source.key, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    var fingerprint: String {
        let modules = providers.map(\.rawValue).sorted().joined(separator: ",")
        // Rebuild old catalogs with session grants once. Otherwise a warm
        // read could serve a pre-migration projection without checking it.
        let versions = self.grants.values.map { grant in
            let base = grant.source.key + "-" + grant.revision
            guard grant.source.kind == AgentRun.kind else { return base }
            return base + "-scope-" + (grant.projectBinding ?? "legacy")
        }.sorted().joined(separator: ",")
        let exclusions = policy.exclusions.map(\.key).sorted().joined(separator: ",")
        let grants = [policy.allowTools, policy.allowProposals, policy.autoBrief, policy.indexOnLoopback, agentsEnabled]
            .map { $0 ? "1" : "0" }.joined()
        return MemoryKey.make("g", "5-value-objects", policy.revision.uuidString, modules, versions, exclusions,
                              grants, policy.toolProjectID?.uuidString ?? "", policy.embedding.identity, TimeZone.current.identifier)
    }
    func accepts(_ item: MemorySourceKey, provider: MemoryProvider, revision: String) -> Bool {
        guard providers.contains(provider), !policy.exclusions.contains(item) else { return false }
        guard provider.individual else { return true }
        guard let grant = grants[item.key], grant.revision == revision else { return false }
        return provider != .sessions || grant.projectBinding != nil
    }
    func permitsRun(_ run: AgentRun, project: UUID?) -> Bool {
        grants[MemorySourceKey(run).key]?.projectBinding == MemoryPermission.binding(project)
    }
}

/// A correction copies a display name that the person did not type. Keep
/// the source of that name separate from their newly authored explanation.
struct MemorySubjectLink: Codable, Equatable, Sendable {
    let origin: MemorySourceKey
    let entity: String
    let splitID: UUID?
}

/// A human entry or an unverified candidate from a worker. The latter
/// always retains its origin when a person reviews its evidence.
public struct MemoryEntry: Record {
    public static let kind = "memoryEntry"
    public let id: UUID
    public let subject: String
    public let predicate: String
    public let object: String
    public let category: MemoryClass
    public let details: String
    public let projectID: UUID?
    public let createdAt: Date
    public let starts: Date?
    public let ends: Date?
    public let method: MemoryOrigin
    public let negated: Bool
    public let runID: UUID?
    public let citation: MemoryEvidence?
    var copiedSubject: MemorySubjectLink?

    public init(subject: String, predicate: String, object: String, category: MemoryClass, details: String = "",
                projectID: UUID? = nil, starts: Date? = nil, ends: Date? = nil, negated: Bool = false,
                method: MemoryOrigin = .person, runID: UUID? = nil, citation: MemoryEvidence? = nil, now: Date = Date()) throws {
        let a = MemoryKey.clean(subject), b = MemoryKey.clean(object)
        let relation = MemoryPredicate(rawValue: MemoryKey.clean(predicate).replacingOccurrences(of: " ", with: "_"))
        guard !a.isEmpty, !b.isEmpty, a.count <= 160, b.count <= 400, a.utf8.count <= 800,
              b.utf8.count <= 2_000, predicate.count <= 80, relation.valid, details.utf8.count <= 12_000,
              ![a, b, details].contains(where: { $0.contains("\0") }) else {
            throw DaymarkError("Enter a subject, a relationship in words and a short value. Keep the explanation under 12,000 bytes.")
        }
        if let starts, let ends, MemoryKey.second(starts) >= MemoryKey.second(ends) { throw DaymarkError("The end must be later than the start.") }
        guard method == .person || method == .worker || method == .model else { throw DaymarkError("Unknown memory author.") }
        self.id = UUID()
        self.subject = a
        self.predicate = relation.rawValue
        self.object = b
        self.category = category
        self.details = details
        self.projectID = projectID
        self.createdAt = MemoryKey.second(now)
        self.starts = starts.map(MemoryKey.second)
        self.ends = ends.map(MemoryKey.second)
        self.method = method
        self.runID = runID
        guard citation?.source.kind != MemoryEntry.kind else { throw DaymarkError("Cite the original source for this entry.") }
        self.citation = citation
        self.negated = negated
    }
}

public struct MemoryFile: Record {
    public static let kind = "memoryFile"
    public let id: UUID
    public var name: String
    public var text: String
    public var projectID: UUID?
    public var updated: Date
    public init(id: UUID = UUID(), name: String, text: String, projectID: UUID? = nil, updated: Date = Date()) throws {
        guard !name.isEmpty, name.utf8.count <= 1_024, !text.isEmpty, text.utf8.count <= 2_000_000,
              !text.contains("\0") && !name.contains("\0") else {
            throw DaymarkError("Choose a named UTF-8 document of at most 2 MB.")
        }
        self.id = id
        self.name = name
        self.text = text
        self.projectID = projectID
        self.updated = MemoryKey.second(updated)
    }
}
