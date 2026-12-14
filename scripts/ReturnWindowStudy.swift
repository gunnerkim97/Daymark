import DaymarkCore
import Foundation

/// Synthetic history only. The civil day and clock are fixed so every
/// trial has the same work hours, meeting and available return choices.
@main struct ReturnWindowStudy {
    static func main() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("Visits.sqlite"))
        let service = ReturnService(db)
        let planner = Planner()
        guard let day = TaskCapture.date("2030-06-12"), let now = planner.date(on: day, minute: 480) else {
            throw DaymarkError("The study date is unavailable.")
        }
        var meeting = WorkItem(title: "Studio meeting")
        meeting.day = day
        meeting.minute = 630
        meeting.duration = 45
        try db.storeTask(meeting)
        let request = ReturnRequest(launch: .create(id: UUID(), title: "Start render", minutes: 15),
                                    check: .create(id: UUID(), title: "Check result", minutes: 15),
                                    day: day, earliest: 540, processMinutes: 75, graceMinutes: 30)
        print("history\tsearch_ms\treview_ms\tconfirm_ms\tnext_minute_ms")
        var previous = 0
        for count in [0, 100, 1_000, 10_000] {
            try db.transaction {
                for n in previous..<count {
                    var task = WorkItem(title: "Submitted pages \(n)")
                    task.day = planner.addingDays(-2 - n % 730, to: day)
                    task.duration = 15
                    task.minute = 540 + n % 300
                    if n % 4 == 0 { task.completedAt = task.day }
                    try db.save(task)
                }
            }
            previous = count
            var samples = [[Double]]()
            for step in 0...5 {
                let (options, search) = try measure { try service.options(request, now: now) }
                guard let pair = options.recommended, pair.launch.start == planner.date(on: day, minute: 555),
                      pair.check.start == planner.date(on: day, minute: 675),
                      options.mostFlexible?.flexibility.either == 900 else {
                    throw DaymarkError("Unexpected schedule in the study.")
                }
                let (draft, review) = try measure { try service.review(request, pair: pair, now: now) }
                let (receipt, confirm) = try measure { try service.reserve(draft, now: now.addingTimeInterval(20)) }
                try service.undo(receipt, now: now.addingTimeInterval(21))
                let delayed = try service.review(request, pair: pair, now: now)
                let (fresh, recheck) = try measure { try service.reserve(delayed, now: now.addingTimeInterval(60)) }
                try service.undo(fresh, now: now.addingTimeInterval(61))
                if step > 0 { samples.append([search, review, confirm, recheck]) }
            }
            let medians = (0..<4).map { index in
                String(format: "%.3f", samples.map { $0[index] }.sorted()[2])
            }
            print(([String(count)] + medians).joined(separator: "\t"))
        }
    }

    static func measure<T>(_ operation: () throws -> T) rethrows -> (T, Double) {
        let start = ProcessInfo.processInfo.systemUptime
        let result = try operation()
        return (result, 1_000 * (ProcessInfo.processInfo.systemUptime - start))
    }
}
