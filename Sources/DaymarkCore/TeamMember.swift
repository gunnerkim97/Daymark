import Foundation

/// A reusable point of view. Profile credentials and workspace content never
/// become part of the member record.
public struct TeamMember: Record {
    public static let kind = "teamMember"
    public let id: UUID
    public var name: String
    public var role: AgentRole
    public var profileID: UUID
    public var instructions: String
    public var brief: String
    public var summary: TeamSummary

    public init(name: String, role: AgentRole, profileID: UUID, instructions: String = "",
                brief: String? = nil, summary: TeamSummary = .outcome) {
        id = UUID()
        self.name = name
        self.role = role
        self.profileID = profileID
        self.instructions = instructions
        self.brief = brief ?? role.example
        self.summary = summary
    }

    func validated() throws -> Self {
        var value = self
        value.name = name.agentTrimmed
        value.instructions = instructions.agentTrimmed
        value.brief = brief.agentTrimmed
        guard (1...60).contains(value.name.count), !value.name.contains(where: \.isNewline),
              value.name.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw DaymarkError("Give this member a single-line name of up to 60 characters.")
        }
        guard !value.brief.isEmpty, value.brief.count <= 6_000 else {
            throw DaymarkError("Write a reusable request of up to 6,000 characters.")
        }
        guard value.instructions.count <= 3_000 else {
            throw DaymarkError("Shorten the instructions to 3,000 characters.")
        }
        return value
    }

    func request(for draft: TeamDraft) -> AgentRequest {
        var blocks = [brief]
        if !instructions.isEmpty { blocks.append("Working instructions\n" + instructions) }
        if !draft.request.agentTrimmed.isEmpty { blocks.append("This assignment\n" + draft.request.agentTrimmed) }
        blocks.append("First sentence\n" + summary.instruction)
        return AgentRequest(prompt: blocks.joined(separator: "\n\n"), profileID: profileID, role: role,
                            taskID: draft.taskID, noteIDs: draft.noteRecipients.contains(id) ? draft.noteIDs : [])
    }
}

/// The response's opening sentence feeds the existing per-run summary.
public enum TeamSummary: String, Codable, CaseIterable, Sendable {
    case outcome, nextAction, uncertainty, decision

    public var label: String {
        switch self {
        case .outcome: return "Main finding"
        case .nextAction: return "Next action"
        case .uncertainty: return "Open question"
        case .decision: return "Decision needed"
        }
    }

    public var instruction: String {
        switch self {
        case .outcome: return "Lead with the most useful finding in one short sentence."
        case .nextAction: return "Lead with the next action the reader can take in one short sentence."
        case .uncertainty: return "Lead with the most important uncertainty or say if the evidence is sufficient."
        case .decision: return "Lead with the decision the reader needs to make, if any."
        }
    }
}

public struct TeamDraft: Equatable, Sendable {
    public var memberIDs: [UUID]
    public var taskID: UUID?
    public var noteIDs: [UUID]
    /// Notes are always opt-in for each recipient, even on the same connection.
    public var noteRecipients: Set<UUID>
    public var request: String

    public init(memberIDs: [UUID], taskID: UUID? = nil, noteIDs: [UUID] = [],
                noteRecipients: Set<UUID> = [], request: String = "") {
        self.memberIDs = memberIDs
        self.taskID = taskID
        self.noteIDs = noteIDs
        self.noteRecipients = noteRecipients
        self.request = request
    }
}
