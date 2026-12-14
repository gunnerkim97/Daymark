import Foundation

/// Project-scoped clients must never learn about measurements from another
/// project. Only a single scope can be represented by one source revision.
enum GoalMemory: MemoryModuleAdapter {
    static let provider = MemoryProvider.goals

    static func describe(_ item: OutcomeGoal) -> MemorySourceDescription? {
        guard let first = item.targets.first,
              item.targets.allSatisfy({ $0.projectID == first.projectID && $0.source != .habit }),
              MemoryScreen.allowed(item.targets.compactMap(\.tag)) else { return nil }
        let project = first.projectID.map {
            MemorySourceDescription.ProjectLink(id: $0, field: "targets[0].projectID")
        }
        return .init(title: item.title, kind: .goal, date: item.start, project: project)
    }

    static func emit(_ item: OutcomeGoal, into output: inout MemoryContribution) {
        // The plan belongs to Goals. No underlying tasks, focus timers,
        // check-in notes, readings or derived completion rates are copied.
        let planned: MemoryClass = item.archived ? .episodic : .prospective
        output.field("archived", value: String(item.archived), predicate: "has_status",
                     object: .init(.value, item.archived ? "Archived" : "Active"))
        output.field("start", value: DiaryDay.key(item.start), predicate: "starts_on",
                     object: .init(.value, DiaryDay.key(item.start)), category: planned)
        output.field("end", value: DiaryDay.key(item.end), predicate: "has_deadline",
                     object: .init(.value, DiaryDay.key(item.end)), category: planned)
        output.passage("why", text: item.why, category: .decision)
        for (index, target) in item.targets.enumerated() {
            let name = MemoryEntity.record(.concept, target.name, target.id)
            let location = "targets[\(index)]"
            output.field(location + ".name", value: target.name, predicate: "measures",
                         object: name, category: planned)
            let number = String(target.target)
            let label = target.label.isEmpty ? number : number + " " + target.label
            output.field(location + ".target", value: number, predicate: "has_target",
                         object: .init(.value, label), category: planned, subject: name)
            if target.source == .value {
                let start = String(target.baseline)
                output.field(location + ".baseline", value: start, predicate: "started_at",
                             object: .init(.value, target.label.isEmpty ? start : start + " " + target.label),
                             category: .episodic, subject: name)
            }
        }
    }
}
