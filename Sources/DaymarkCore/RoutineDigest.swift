import Foundation

struct RoutineResult {
    let summary: String
    var note: Note?
    var count = 0
    var preview: RoutineFeedPreview?
    var failed = false
}

enum RoutineDigest {
    private static func note(_ routine: Routine, at date: Date, digest: NoteDigest) -> Note {
        let formatter = DateFormatter()
        formatter.calendar = routine.calendar
        formatter.timeZone = routine.calendar.timeZone
        formatter.dateStyle = .medium
        var note = Note(title: "\(routine.title) — \(formatter.string(from: date))", body: digest.markdown)
        note.digest = digest
        note.tags = [routine.title]
        note.origin = "Routine"
        note.createdAt = date
        note.updatedAt = date
        return note
    }

    static func feed(_ routine: Routine, entries: [RoutineEntry], at date: Date) -> RoutineResult {
        guard routine.sources.count == 1 else { return RoutineResult(summary: "Check each source.", failed: true) }
        let batch = RoutineFeedBatch(job: routine, captures: [.init(entries: entries, issue: nil)])
        do { return try feed(routine, preview: batch.preview(), at: date) }
        catch { return RoutineResult(summary: error.localizedDescription, failed: true) }
    }

    static func feed(_ routine: Routine, preview: RoutineFeedPreview, at date: Date) -> RoutineResult {
        let repository = routine.action == .githubStars
        let articles = preview.kept.map(\.article)
        if preview.errors == preview.reports.count {
            let summary = preview.reports.count == 1 ? preview.reports[0].issue ?? "Check this source." :
                "Couldn’t read any of the \(preview.errors) sources."
            return RoutineResult(summary: summary, preview: preview, failed: true)
        }
        let warning = preview.errors == 0 ? "" : (preview.errors == 1 ? "One source failed." : "\(preview.errors) sources failed.")
        guard !articles.isEmpty else {
            let empty: String
            if preview.items.isEmpty && repository { empty = "No public stars found. Private profiles may appear empty." }
            else if preview.items.contains(where: { $0.decision == .known }) { empty = "No new items" }
            else if !preview.items.isEmpty { empty = "No matches for these filters" }
            else { empty = "No new items" }
            let message = warning.isEmpty ? empty : empty + (empty.hasSuffix(".") ? " " : ". ") + warning
            return RoutineResult(summary: message, preview: preview)
        }
        let digest = NoteDigest.reading(articles: articles, repositories: repository, firstRun: preview.firstCheck)
        var record = note(routine, at: date, digest: digest)
        if routine.sources.count == 1 {
            record.sourceURL = repository ? "https://github.com/\(routine.source)?tab=stars" : routine.source
        }
        let summary = warning.isEmpty ? digest.summary : digest.summary + ". " + warning
        return RoutineResult(summary: summary, note: record, count: articles.count, preview: preview)
    }

    static func tasks(_ routine: Routine, items: [WorkItem], at date: Date) -> RoutineResult {
        let calendar = routine.calendar
        // CivilDay decodes the calendar date at local midnight. Map the
        // routine's pinned day to the same representation before comparing.
        let local = Calendar(identifier: .gregorian)
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let today = local.date(from: components) ?? local.startOfDay(for: date)
        let tomorrow = local.date(byAdding: .day, value: 1, to: today) ?? today
        let open = items.filter { !$0.isDone }.sorted(by: WorkItem.plannedOrder)
        let planned = open.filter { $0.belongs(to: today, calendar: local) }

        func section(_ kind: NoteDigest.Group.Kind, _ items: [WorkItem]) -> NoteDigest.Group {
            let rows = items.prefix(100).map { item in
                let status: NoteDigest.Row.Status
                if item.isDone { status = .finished }
                else if item.isOverdue(asOf: today, calendar: local) { status = .overdue }
                else if let deadline = item.deadline, deadline < tomorrow { status = .dueToday }
                else { status = .open }
                let minute = item.completedAt.map {
                    calendar.component(.hour, from: $0) * 60 + calendar.component(.minute, from: $0)
                } ?? (kind == .deadlines ? nil : item.minute)
                let duration = kind == .deadlines || item.isDone ? nil : min(1440, max(0, item.duration))
                return NoteDigest.Row(taskID: item.id, title: String(item.title.prefix(300)), status: status,
                                      minute: minute, duration: duration)
            }
            return NoteDigest.Group(kind: kind, rows: rows, count: items.count)
        }

        let groups: [NoteDigest.Group]
        let minutes: Int?
        if routine.action == .dayPlan {
            let due = open.filter {
                (($0.deadline ?? .distantFuture) < tomorrow || $0.isOverdue(asOf: today, calendar: local))
                    && !$0.belongs(to: today, calendar: local)
            }
            let duration = planned.reduce(0) { $0 + min(1440, max(0, $1.duration)) }
            minutes = duration
            groups = [section(.planned, planned), section(.deadlines, due)]
        } else {
            let upcoming = open.filter { $0.belongs(to: tomorrow, calendar: local) }
            let completed = items.filter { item in
                item.completedAt.map { calendar.isDate($0, inSameDayAs: date) } ?? false
            }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            minutes = nil
            groups = [section(.finished, completed), section(.remaining, planned), section(.tomorrow, upcoming)]
        }
        let digest = NoteDigest.tasks(groups: groups, plannedMinutes: minutes)
        let record = note(routine, at: date, digest: digest)
        return RoutineResult(summary: digest.summary, note: record, count: groups.reduce(0) { $0 + $1.count })
    }
}
