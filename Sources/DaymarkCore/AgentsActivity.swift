import Foundation

/// A concise, ordered history of user-visible changes. Raw provider events,
/// command output, credentials and prompts are never appended here.
public struct AgentActivity: Codable, Equatable, Sendable {
    public let date: Date
    public let status: AgentStatus
    public let summary: String
    public let sequence: Int?

    init(_ run: AgentRun) {
        date = run.updatedAt
        status = run.status
        summary = run.summary
        sequence = run.provider == .external ? run.sequence : nil
    }
}

extension AgentRun {
    public static var activityLimit: Int { 32 }
    mutating func recordChange(from old: AgentRun) {
        guard old.summary != summary || old.status != status else { return }
        var timeline = activity ?? [AgentActivity(old)]
        timeline.append(AgentActivity(self))
        activity = Array(timeline.suffix(Self.activityLimit))
    }
}
