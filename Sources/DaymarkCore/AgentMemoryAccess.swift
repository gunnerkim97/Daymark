import Foundation

/// A grant covers named projects on one revision of a saved connection. A
/// policy change or a new Keychain value (profile save) requires fresh consent.
struct AgentMemoryGrant: Record {
    static let kind = "agentMemoryGrant"
    let id: UUID
    let scope: String
    let projects: [UUID]
    let revision: UUID
}

/// A desktop choice. Callers cannot manufacture a consent token or approve a
/// previously displayed endpoint after it has changed.
public struct AgentMemoryOptions: Equatable, Sendable {
    public let profile: AgentProfile
    public let taskID: UUID?
    public let projectID: UUID?
    public let projectName: String?
    public let providers: [MemoryProvider]
    public let budget: MemoryBudget
    public let allowsTools: Bool
    public let approved: Bool
    public let savedGrants: Int
    let scope: String
    let policyRevision: UUID
    let revision: UUID?
}

extension AgentService {
    static var staleMemory: DaymarkError {
        DaymarkError("The evidence, connection or sharing permission changed. Review this request again.")
    }

    /// Read only authorized project/task names. In particular an unassigned,
    /// private, deleted or excluded task must never widen a search to all projects.
    func memoryProject(_ taskID: UUID?, in scope: MemoryScope) throws -> Project? {
        guard let taskID, scope.providers.isSuperset(of: [.projects, .tasks]),
              let task = try database.memoryRow(.init(kind: WorkItem.kind, id: taskID)) else { return nil }
        var reader = MemorySourceReader(workspace: database, scope: scope)
        guard let projectID = try reader.project(task)?.project else { return nil }
        return try database.get(Project.self, id: projectID)
    }

    public func memoryOptions(profileID: UUID, taskID: UUID?) throws -> AgentMemoryOptions? {
        try database.memoryRead {
            guard let scope = try? MemoryScope(database, access: .assistant), scope.agentsEnabled,
                  let profile = try database.get(AgentProfile.self, id: profileID), profile.provider != .external,
                  let sequence = try database.proposalSequence(AgentProfile.self, id: profileID) else { return nil }
            let project = try memoryProject(taskID, in: scope)
            let policy = scope.policy
            let grant = try database.get(AgentMemoryGrant.self, id: profileID)
            let profileHash = try MemoryKey.digest(Database.encoder().encode(profile))
            let binding = MemoryKey.make("access", scope.fingerprint, profileHash, String(sequence))
            let tools = policy.allowTools && (policy.toolProjectID == nil || policy.toolProjectID == project?.id)
            let approved = grant?.scope == binding && project.map { grant?.projects.contains($0.id) == true } == true
            return AgentMemoryOptions(profile: profile, taskID: taskID, projectID: project?.id, projectName: project?.name,
                                      providers: MemoryProvider.allCases.filter(scope.providers.contains),
                                      budget: policy.budget, allowsTools: tools, approved: approved,
                                      savedGrants: grant?.projects.count ?? 0, scope: binding,
                                      policyRevision: policy.revision, revision: grant?.revision)
        }
    }

    /// This action is available on the Mac only. Tools cannot grant themselves access.
    public func approveBriefings(_ reviewed: AgentMemoryOptions) throws {
        try database.transaction {
            let id = reviewed.profile.id
            guard let projectID = reviewed.projectID,
                  try memoryOptions(profileID: id, taskID: reviewed.taskID) == reviewed else {
                throw Self.staleMemory
            }
            try reviewed.profile.validate()
            let previous = try database.get(AgentMemoryGrant.self, id: id)
            var projects = previous?.scope == reviewed.scope ? previous?.projects ?? [] : []
            guard !projects.contains(projectID) else { return }
            projects.append(projectID)
            try database.save(AgentMemoryGrant(id: id, scope: reviewed.scope, projects: projects, revision: UUID()))
        }
    }

    /// Revocation also works when the selected task was deleted or settings
    /// have invalidated a grant. It never depends on an available memory index.
    public func revokeBriefings(profileID: UUID, projectID: UUID? = nil) throws {
        try database.transaction {
            guard let grant = try database.get(AgentMemoryGrant.self, id: profileID) else { return }
            let keep = grant.projects.filter { projectID != nil && $0 != projectID }
            if keep.isEmpty {
                try database.delete(AgentMemoryGrant.self, id: profileID)
            } else if keep != grant.projects {
                try database.save(AgentMemoryGrant(id: profileID, scope: grant.scope, projects: keep, revision: UUID()))
            }
        }
    }
}
