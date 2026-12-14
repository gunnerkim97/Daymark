import Foundation

/// A local projection from one workspace snapshot. This type is intentionally
/// absent from the tool schema. No catalog, search index or model is involved.
public struct MemoryApprovalPreview: Sendable {
    public struct Passage: Sendable, Identifiable {
        public let evidence: MemoryEvidence
        public let linkedTask: String?
        public var id: String { evidence.id }
    }

    public let title: String
    public let project: UUID?
    public let projectName: String?
    public let passages: [Passage]
    public let toolScopeMatches: Bool
    public let automaticIndexing: Bool
}

extension MemoryService {
    /// Preview exactly one private source. Keep the provider, project,
    /// task, parent conversation, credential and private tag checks intact.
    public func approvalPreview(_ permission: MemoryPermission) throws -> MemoryApprovalPreview {
        try requireDesktop()
        return try database.memoryRead {
            let key = permission.source
            guard [DiaryEntry.kind, AgentRun.kind].contains(key.kind),
                  try database.memoryPermission(for: key) == permission,
                  let raw = try database.memoryRow(key) else {
                throw DaymarkError("The selected version changed. Reopen the list and review the current version.")
            }
            let scope = try MemoryScope(database, access: .desktop, previewing: permission)
            var reader = MemorySourceReader(workspace: database, scope: scope)
            guard let source = try reader.project(raw), source.source == key,
                  source.revision == permission.revision, !source.observations.isEmpty else {
                throw DaymarkError("No text is available for this version. Check the source, its linked work and any required permissions.")
            }
            let policy = scope.policy
            var seen = Set<String>(), passages = [MemoryApprovalPreview.Passage]()
            for item in source.observations {
                try Task.checkCancellation()
                let evidence = item.evidence
                guard evidence.source == key, evidence.revision == permission.revision,
                      seen.insert(evidence.location).inserted else { continue }
                passages.append(.init(evidence: evidence, linkedTask: evidence.location == "taskID" ? item.object.name : nil))
            }
            // The reader has already checked that the task and project are in scope.
            let name = try source.project.flatMap { try database.get(Project.self, id: $0)?.name }
            return MemoryApprovalPreview(title: source.title, project: source.project, projectName: name, passages: passages,
                                         toolScopeMatches: policy.allowTools && (policy.toolProjectID == nil || policy.toolProjectID == source.project),
                                         automaticIndexing: policy.indexOnLoopback)
        }
    }
}
