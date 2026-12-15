#if DEBUG
import Foundation

@MainActor
enum PocketQuickAddChecks {
    static func run(root: URL) throws {
        // Only called from PocketChecks after it has validated the disposable
        // preview directory. Keep these records out of the remaining fixtures.
        let url = root.appendingPathComponent("QuickAdd-\(UUID().uuidString).sqlite")
        let store = try PocketStore(database: Database(url: url))
        let other = try Database(url: url)
        guard let today = TaskCapture.date("2027-01-04"),
              let tomorrow = TaskCapture.date("2027-01-05"),
              let friday = TaskCapture.date("2027-01-08") else {
            throw DaymarkError("Expected the quick add dates.")
        }

        func draft(_ line: String, literal: Bool = false, fromToday: Bool = false,
                   project: UUID? = nil) -> PocketQuickDraft {
            PocketQuickDraft(line, id: UUID(), now: today, projects: store.projects,
                             literal: literal, today: fromToday, projectID: project)
        }

        func check(_ condition: Bool, _ step: String) throws {
            if !condition { throw DaymarkError("Quick add failed during \(step).") }
        }

        func reject(_ input: PocketQuickDraft, name: String? = nil, now: Date? = nil) throws {
            let tasks = try other.all(WorkItem.self)
            let projects = try other.all(Project.self)
            do {
                _ = try store.saveQuickTask(input, approvedProject: name, now: now ?? today)
            } catch is DaymarkError {
                try check(try other.all(WorkItem.self) == tasks && other.all(Project.self) == projects,
                          "preserving the workspace after rejection")
                return
            }
            throw DaymarkError("Quick add accepted an invalid preview.")
        }

        let en = draft("Review proofs tomorrow at 3pm 45m #print")
        let ko = draft("교정본 검토 내일 오후 3시 45m #인쇄")
        let mistyped = "Review dkssud tomorrow #print"
        guard let change = KeyboardLayoutRecovery.suggestions(for: mistyped).first(where: { $0.source == "dkssud" }),
              let corrected = change.applying(to: mistyped) else {
            throw DaymarkError("Expected a keyboard correction for the selected word.")
        }
        let repaired = draft(corrected)
        try check(repaired.task.title == "Review 안녕" && repaired.task.day == tomorrow &&
                  repaired.task.tags == ["print"] && change.restoring(corrected) == mistyped &&
                  change.restoring(corrected + "!") == nil, "keyboard correction, restore and stale undo")
        try check(en.task.title == "Review proofs" && ko.task.title == "교정본 검토" &&
                  en.task.tags == ["print"] && ko.task.tags == ["인쇄"], "extracting titles and tags")
        for input in [en, ko] {
            try check(input.problem == nil && input.task.day == tomorrow &&
                      input.task.minute == 900 && input.task.duration == 45, "equivalent clock times")
        }
        try check(draft("Post a letter", fromToday: true).task.day == today &&
                  draft("교정 금요일까지", fromToday: true).task.day == nil &&
                  draft("교정 금요일까지", fromToday: true).task.deadline == friday &&
                  draft("Proof every day !!!").task.repetition == .daily,
                  "today, deadline and repeat handling")
        try check(try other.all(WorkItem.self).isEmpty && other.all(Project.self).isEmpty, "read-only preview")
        try reject(en, now: tomorrow)
        try reject(draft("오늘 과수원 내일"))
        try reject(draft("One\nTwo"))
        try reject(draft("  "))
        try reject(draft("Paper +Studio +Other"))
        let original = draft("오늘 과수원 내일", literal: true)
        try check(original.task.title == "오늘 과수원 내일" && original.task.day == nil &&
                  original.problem == nil, "literal text")

        let korean = draft("교정본 검토 내일 오후 3시 45m 금요일까지 !!! +\"사진 일기\" #인쇄")
        try check(korean.createProject && korean.task.priority == 3 && korean.task.deadline == friday,
                  "new project details")
        try reject(korean)
        let created = try store.saveQuickTask(korean, approvedProject: "사진 일기", now: today)
        try reject(korean, name: "사진 일기")
        let matching = draft("Review proofs +\"사진   일기\" tomorrow")
        let filed = try store.saveQuickTask(matching, now: today)
        try check(try created.projectID != nil && filed.projectID == created.projectID &&
                  other.all(Project.self).count == 1 && other.all(WorkItem.self).count == 2,
                  "reusing an existing matching project")

        let unclaimed = draft("Write +Studio")
        var studio = Project(name: "STUDIO")
        try other.save(studio)
        try reject(unclaimed, name: "Studio")
        try store.refresh()
        let beforeRename = draft("Write +Studio")
        let filtered = draft("Plain", project: studio.id)
        try check(!beforeRename.createProject && beforeRename.task.projectID == studio.id &&
                  filtered.task.projectID == studio.id, "matching and filtered destinations")
        studio.name = "Field studio"
        try other.save(studio)
        try reject(beforeRename)
        try reject(filtered)
        studio.archived = true
        try other.save(studio)
        try other.save(Project(name: "사진 일기"))
        try store.refresh()
        try reject(draft("Write +\"Field studio\""), name: "Field studio")
        try reject(draft("Read +\"사진 일기\""))
    }
}
#endif
