import Foundation

/// Only the authored part of each day's briefing travels. Acknowledging an
/// alert on one Mac must not hide an unrelated alert on a second Mac.
struct ArchiveBrief: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    let dayKey: String
    let intention: String
    let taskIDs: [UUID]

    init(_ source: BriefPlan) {
        id = source.id
        dayKey = source.dayKey
        intention = source.intention
        taskIDs = source.taskIDs
    }

    var empty: Bool { intention.isEmpty && taskIDs.isEmpty }

    func restored() throws -> BriefPlan {
        guard let day = TaskCapture.date(dayKey, calendar: Calendar(identifier: .gregorian)),
              intention.count <= BriefPlan.intentionLimit, !intention.contains("\0"),
              taskIDs.count <= BriefPlan.taskLimit, Set(taskIDs).count == taskIDs.count else {
            throw DaymarkError("Check the date, intention and priorities in this briefing.")
        }
        var result = BriefPlan(day: day)
        guard result.id == id, result.dayKey == dayKey else {
            throw DaymarkError("A briefing’s date does not match its record ID.")
        }
        result.intention = intention
        result.taskIDs = taskIDs
        return result
    }
}

extension ArchiveContent {
    /// A view may deliberately travel without its project. Validate the
    /// criteria independently and count the missing link in the preview.
    func validatePlanning() throws {
        for (index, rule) in taskViews.enumerated() {
            var criteria = rule
            criteria.projectID = nil
            let title = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rule.isStarter, !title.isEmpty, title == rule.name, title.count <= 120,
                  !title.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
                  rule.projectID == nil || !rule.unassigned,
                  criteria.issue(projects: []) == nil else {
                throw DaymarkError("Check the name, project and filters in saved view \(index + 1).")
            }
        }
        for (index, template) in taskTemplates.enumerated() {
            guard template.name.utf8.count <= 32_768, !template.name.contains("\0"),
                  template.rows.allSatisfy({ row in
                      row.title.count <= 8192 && !row.title.contains("\0") &&
                      row.notes.utf8.count <= 4_194_304 && row.steps.count <= 5_000 &&
                      row.steps.allSatisfy { $0.count <= 8192 && !$0.contains("\0") } &&
                      row.tags.count <= 1000 &&
                      row.tags.allSatisfy { $0.utf8.count <= 4096 && !$0.contains("\0") }
                  }),
                  (try? template.validated()) == template else {
                throw DaymarkError("Check the name, offsets, steps and estimates in template \(index + 1).")
            }
        }
        for (index, playbook) in playbooks.enumerated() {
            guard !playbook.isExample, (try? playbook.validated()) == playbook else {
                throw DaymarkError("Check the title and inputs in playbook \(index + 1).")
            }
        }
        guard workingHours.count <= 1 else { throw DaymarkError("Include only one weekly schedule.") }
        let calendar = Calendar(identifier: .gregorian)
        for hours in workingHours {
            guard hours.issue == nil, hours.exceptions.allSatisfy({ value in
                calendar.component(.era, from: value.date) == 1 &&
                    (1...9999).contains(calendar.component(.year, from: value.date))
            }) else {
                throw DaymarkError("Check the weekly schedule, breaks and exception dates in working hours.")
            }
        }
        for brief in briefings { _ = try brief.restored() }
    }
}
