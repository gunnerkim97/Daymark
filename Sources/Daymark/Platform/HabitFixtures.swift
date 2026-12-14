#if DEBUG
import SwiftUI
import DaymarkCore

extension RenderFixtures {
    static func installHabits(_ model: Workspace, long: Bool) throws {
        guard model.isPreview else { throw DaymarkError("Habits need a disposable workspace.") }
        let date = model.now
        let first = Planner().addingDays(-90, to: date)
        let weekday = Array(Recurrence.Weekday.allCases.prefix(5))
        var pages = Habit(title: long ? "아침에 스무 쪽 읽고 마음에 드는 문장 하나를 적기" : "Read before work",
                          unit: "pages", symbol: .book, tint: .teal, goal: .init(from: first, target: 20))
        var piano = Habit(title: "Practice piano", unit: "min", symbol: .music, tint: .violet,
                          goal: .init(from: first, target: 15, days: weekday))
        var walk = Habit(title: "Walk by the river", symbol: .walk, tint: .green, goal: .init(from: first))
        for index in 0...90 {
            let day = Planner().addingDays(-index, to: date)
            let code = ((index * 37 + index * index) % 29)
            if index == 0 {
                pages = try pages.recording(day: day, amount: 12, now: date)
            } else if index == 10 {
                pages = try pages.recording(day: day, amount: 0, skipped: true, now: date)
            } else if code > 3 || index < 8 {
                pages = try pages.recording(day: day, amount: code > 10 || index < 8 ? 20 : 12, now: date)
            }
            if piano.scheduled(on: day), index % 6 != 5 {
                piano = try piano.recording(day: day, amount: code < 16 ? 15 : 5, now: date)
            }
            if index % 7 != 4 { walk = try walk.recording(day: day, amount: 1, now: date) }
        }
        for item in [pages, piano, walk,
                     Habit(title: "Write in the studio", measure: .focus, symbol: .pencil, tint: .orange,
                           goal: .init(from: first, target: 60)),
                     Habit(title: "Send one proof", measure: .tasks, tag: "print", symbol: .tasks,
                           tint: .blue, goal: .init(from: first))] { try model.db.save(item) }
        model.reload()
    }
}
#endif
