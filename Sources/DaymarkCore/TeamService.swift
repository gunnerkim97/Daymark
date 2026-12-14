import Foundation

/// An immutable, single-use preview. The approval token lives in memory and
/// expires with the preview. There is no database write until approval.
public final class TeamPreview: Sendable, Identifiable {
    public struct Recipient: Identifiable, Equatable, Sendable {
        public var id: UUID { member.id }
        public let member: TeamMember
        public let profile: AgentProfile
        public let request: AgentRequest
        public let message: String
    }

    public let id = UUID()
    public let draft: TeamDraft
    public let recipients: [Recipient]
    private let approval = TeamApproval()

    fileprivate init(draft: TeamDraft, recipients: [Recipient]) {
        self.draft = draft
        self.recipients = recipients
    }

    fileprivate func approveOnce() throws {
        try approval.claim()
    }
}

private final class TeamApproval: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func claim() throws {
        try lock.withLock {
            guard !used else { throw DaymarkError("This preview has already been used. Review a new one to send again.") }
            used = true
        }
    }
}

public struct TeamBatch: Identifiable, Sendable {
    public let id: UUID
    public let runIDs: [UUID]
}

public struct TeamService: Sendable {
    public static let recipientLimit = 4
    public let agents: AgentService
    private var database: Database { agents.database }

    public init(agents: AgentService) { self.agents = agents }
    public init(database: Database) { agents = AgentService(database: database) }

    @discardableResult
    public func save(_ member: TeamMember, replacing original: TeamMember? = nil) throws -> TeamMember {
        let member = try member.validated()
        return try database.transaction {
            guard (original == nil || original?.id == member.id),
                  try database.get(TeamMember.self, id: member.id) == original else {
                throw DaymarkError("This member changed. Reopen it before saving.")
            }
            guard let profile = try database.get(AgentProfile.self, id: member.profileID) else {
                throw DaymarkError("Choose a saved connection.")
            }
            try profile.validate()
            let members = try database.all(TeamMember.self)
            guard !members.contains(where: {
                $0.id != member.id && $0.name.localizedCaseInsensitiveCompare(member.name) == .orderedSame
            }) else {
                throw DaymarkError("Another member has that name. Choose a distinct name.")
            }
            try database.save(member)
            return member
        }
    }

    public func remove(_ member: TeamMember) throws {
        try database.transaction {
            guard try database.get(TeamMember.self, id: member.id) == member else {
                throw DaymarkError("This member changed. Review it again before removing.")
            }
            try database.delete(TeamMember.self, id: member.id)
        }
    }

    public func preview(_ draft: TeamDraft) throws -> TeamPreview {
        try database.transaction {
            TeamPreview(draft: draft, recipients: try recipients(draft))
        }
    }

    private func recipients(_ draft: TeamDraft) throws -> [TeamPreview.Recipient] {
        let ids = Set(draft.memberIDs)
        guard (1...Self.recipientLimit).contains(draft.memberIDs.count), ids.count == draft.memberIDs.count else {
            throw DaymarkError("Choose one to \(Self.recipientLimit) different members.")
        }
        guard draft.noteRecipients.isSubset(of: ids),
              draft.noteIDs.isEmpty == draft.noteRecipients.isEmpty else {
            throw DaymarkError("Choose which members can read the attached notes.")
        }
        guard draft.request.count <= 6_000 else { throw DaymarkError("Shorten this assignment to 6,000 characters.") }
        return try draft.memberIDs.map { id in
            guard let stored = try database.get(TeamMember.self, id: id) else {
                throw DaymarkError("A team member was removed. Review your selection.")
            }
            let member = try stored.validated()
            guard let profile = try database.get(AgentProfile.self, id: member.profileID) else {
                throw DaymarkError("Choose a new connection for \(member.name).")
            }
            try profile.validate()
            let request = member.request(for: draft)
            return TeamPreview.Recipient(member: member, profile: profile, request: request,
                                         message: try agents.message(for: request))
        }
    }

    /// Recompute all recipient payloads in the same transaction that queues
    /// the batch. Swift String equality alone can ignore Unicode byte changes.
    public func prepare(_ preview: TeamPreview) throws -> TeamBatch {
        try preview.approveOnce()
        return try database.transaction {
            let current = try recipients(preview.draft)
            let encoder = Database.encoder()
            for (reviewed, fresh) in zip(preview.recipients, current) {
                guard reviewed.member == fresh.member,
                      try encoder.encode(reviewed.profile) == encoder.encode(fresh.profile),
                      reviewed.message.utf8.elementsEqual(fresh.message.utf8) else {
                    throw DaymarkError("A member, connection or attachment changed. Review the updated requests before sending.")
                }
            }
            let ids = try current.map { recipient in
                var run = try agents.prepare(recipient.request)
                run.teamMemberID = recipient.id
                run.teamMemberName = recipient.member.name
                run.teamBatchID = preview.id
                let shared = preview.draft.request.agentTrimmed
                run.title = (shared.isEmpty ? recipient.member.brief : shared).agentLine(limit: 90)
                try database.save(run)
                return run.id
            }
            return TeamBatch(id: preview.id, runIDs: ids)
        }
    }

    /// Wait for every independent job, even if one was cancelled before it
    /// could start. Provider errors are recorded by AgentService on that run.
    @discardableResult
    public func execute(_ batch: TeamBatch) async throws -> [AgentRun] {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for id in batch.runIDs {
                group.addTask {
                    guard let run = try database.get(AgentRun.self, id: id), run.teamBatchID == batch.id,
                          run.status == .queued else { return }
                    do { try await agents.execute(id) }
                    catch {
                        // A cancellation or another process claiming this run
                        // during the race is handled by the recorded state.
                        if try database.get(AgentRun.self, id: id)?.status == .queued { throw error }
                    }
                }
            }
            // waitForAll drains outstanding jobs before rethrowing an error.
            try await group.waitForAll()
            return try batch.runIDs.compactMap { try database.get(AgentRun.self, id: $0) }
        }
    }
}
