import Foundation

struct RoutineResult {
    let summary: String
    var note: Note?
    var count = 0
    var knownEntries: [String]?
    var failed = false
}

enum RoutineDigest {
    /// Keep source text inside the generated paragraph. Imported headlines cannot add
    /// Markdown links or note graph edges on behalf of the user.
    private static func literal(_ text: String) -> String {
        let safe = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result = ""
        for character in safe {
            if "\\*_[]`<>".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
    }

    private static func note(_ routine: Routine, at date: Date, body: String) -> Note {
        let formatter = DateFormatter()
        formatter.calendar = routine.calendar
        formatter.timeZone = routine.calendar.timeZone
        formatter.dateStyle = .medium
        var note = Note(title: "\(routine.title) · \(formatter.string(from: date))", body: body)
        note.tags = [routine.title]
        note.origin = "Routine"
        note.createdAt = date
        note.updatedAt = date
        return note
    }

    static func feed(_ routine: Routine, entries: [RoutineEntry], at date: Date) -> RoutineResult {
        let known = Set(routine.knownEntries)
        let incoming = entries.filter { !known.contains($0.id) }
        let remembered = entries.map(\.id) + routine.knownEntries.filter { id in !entries.contains { $0.id == id } }
        let fresh = Array(incoming.prefix(known.isEmpty ? 20 : 100))
        let repository = routine.action == .githubStars
        guard !fresh.isEmpty else {
            let empty = repository && entries.isEmpty ? "No public stars found. Private profiles may appear empty." : "No new items"
            return RoutineResult(summary: empty)
        }
        let paragraphs = fresh.map { entry in
            let title = literal(entry.title)
            let headline: String
            if let url = entry.url, url.absoluteString.utf8.count <= 4096 {
                let address = url.absoluteString.replacingOccurrences(of: "(", with: "%28").replacingOccurrences(of: ")", with: "%29")
                headline = "[\(title)](\(address))"
            } else { headline = "**\(title)**" }
            return entry.detail.isEmpty ? headline : headline + "\n" + literal(entry.detail)
        }
        var record = note(routine, at: date, body: paragraphs.joined(separator: "\n\n"))
        record.sourceURL = repository ? "https://github.com/\(routine.source)?tab=stars" : routine.source
        let noun = repository ? (fresh.count == 1 ? "repository" : "repositories") : (fresh.count == 1 ? "headline" : "headlines")
        let summary = "Saved \(fresh.count) " + (known.isEmpty ? "recent " : "new ") + noun
        return RoutineResult(summary: summary, note: record, count: fresh.count, knownEntries: Array(remembered.prefix(1500)))
    }

    static func tasks(_ routine: Routine, items: [WorkItem], at date: Date) -> RoutineResult {
        let calendar = routine.calendar
        let today = calendar.startOfDay(for: date)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        let open = items.filter { !$0.isDone }.sorted(by: WorkItem.plannedOrder)
        let planned = open.filter { $0.belongs(to: today, calendar: calendar) }
        let due = open.filter { (($0.deadline ?? .distantFuture) < tomorrow || $0.isOverdue(asOf: today, calendar: calendar)) && !$0.belongs(to: today, calendar: calendar) }
        let upcoming = open.filter { $0.belongs(to: tomorrow, calendar: calendar) }
        let completed = items.filter { item in
            item.completedAt.map { calendar.isDate($0, inSameDayAs: today) } ?? false
        }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }

        func section(_ title: String, _ rows: [WorkItem], _ empty: String, times: Bool = false) -> String {
            let lines = rows.prefix(100).map { item -> String in
                let prefix = times ? item.minute.map { String(format: "%02d:%02d · ", $0 / 60, $0 % 60) } ?? "" : ""
                let overdue = item.isOverdue(asOf: today, calendar: calendar) && !item.isDone ? " · overdue" : ""
                return "• " + prefix + literal(String(item.title.prefix(300))) + overdue
            }
            var body = lines.isEmpty ? empty : lines.joined(separator: "\n")
            if rows.count > lines.count { body += "\n… and \(rows.count - lines.count) more." }
            return "**\(title)**\n" + body
        }

        let summary: String
        let sections: [String]
        let count: Int
        if routine.action == .dayPlan {
            let duration = planned.reduce(0) { $0 + min(1440, max(0, $1.duration)) }
            summary = "\(planned.count) planned · \(duration) min · \(due.count) other deadlines"
            sections = [
                section("Today’s plan", planned, "No open tasks scheduled for today.", times: true),
                section("Due or overdue outside today’s plan", due, "No other tasks due.")
            ]
            count = planned.count + due.count
        } else {
            summary = "\(completed.count) completed · \(planned.count) open today · \(upcoming.count) tomorrow"
            sections = [
                section("Finished today", completed, "No completed tasks recorded today."),
                section("Still on today’s list", planned, "Nothing left on today’s list."),
                section("Tomorrow", upcoming, "No tasks planned yet.", times: true)
            ]
            count = completed.count + planned.count + upcoming.count
        }
        let record = note(routine, at: date, body: ([summary] + sections).joined(separator: "\n\n"))
        return RoutineResult(summary: summary, note: record, count: count)
    }
}
