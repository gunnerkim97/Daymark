#if DEBUG
import Foundation

/// Offline capture fixture, excluded from the packaged commands and app.
/// Returns sample values without opening a database, model or network request.
public extension ReadingQueue {
    static func samples(at date: Date, longTitles: Bool) throws -> [(Routine, RoutineRun, Note)] {
        func make(_ action: RoutineAction, _ title: String, _ input: String,
                  _ entries: [RoutineEntry], at time: Date) throws -> (Routine, RoutineRun, Note) {
            var job = Routine(title: title, action: action, schedule: .daily(minute: 480))
            job.enabled = false
            job.source = input
            let result = RoutineDigest.feed(job, entries: entries, at: time)
            guard let note = result.note else { throw DaymarkError("A reading fixture needs a digest.") }
            var run = RoutineRun(routineID: job.id, startedAt: time, scheduled: true)
            run.noteID = note.id
            run.entryCount = entries.count
            run.status = .succeeded
            run.finishedAt = time
            run.summary = result.summary
            job.status = .succeeded
            job.lastRun = time
            job.latestRunID = run.id
            job.summary = result.summary
            return (job, run, note)
        }
        let long = String(repeating: "인쇄를 위한 종이의 색상과 표면을 비교하는 사진 작업자의 기록 ", count: 8)
        let top = longTitles ? long : "How paper changes a photograph"
        let articles = [
            RoutineEntry(key: "paper", title: top, detail: longTitles ? long :
                "A printmaker compares the same river photograph on four paper stocks. The softest sheet keeps detail in the shadows but changes the color of the sky.",
                url: URL(string: "https://print.example.org/field-notes/paper")),
            RoutineEntry(key: "fold", title: "A pocket guide to folding a field journal",
                         detail: "A simple folded sheet for recording names, places and frame numbers.",
                         url: URL(string: "https://print.example.org/field-notes/fold")),
            RoutineEntry(key: "no-link", title: "Friday workshop notes", detail: "", url: nil)
        ]
        let stars = [
            RoutineEntry(key: "1", title: "studio/contact-sheet", detail: "Lay out and annotate proof sheets.",
                         url: URL(string: "https://github.com/example/contact-sheet"), language: "Swift"),
            RoutineEntry(key: "2", title: "press/folio", detail: "A page ordering tool for folded books.",
                         url: URL(string: "https://github.com/example/folio"), language: "Rust")
        ]
        let more = [RoutineEntry(key: "studio", title: "일상의 풍경을 담은 작은 사진집",
                                 detail: "사진가의 일기와 동네 풍경에서 출발한 소규모 인쇄 프로젝트.",
                                 url: URL(string: "https://weekly.example.org/photobook"))]
        return [
            try make(.feed, longTitles ? String(long.prefix(115)) : "Print journals", "https://print.example.org/feed.xml", articles, at: date),
            try make(.githubStars, "Bookmaking tools", "studio", stars, at: date.addingTimeInterval(-50_000)),
            try make(.feed, "Independent publishers", "https://weekly.example.org/feed.xml", more, at: date.addingTimeInterval(-120_000))
        ]
    }
}
#endif
