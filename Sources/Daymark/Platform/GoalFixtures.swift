#if DEBUG
import SwiftUI
import DaymarkCore

extension RenderFixtures {
    static func installGoals(_ model: Workspace, long: Bool) throws {
        guard model.isPreview else { throw DaymarkError("A goal sample requires an isolated workspace.") }
        let now = model.now
        func day(_ offset: Int) -> Date { Planner().addingDays(offset, to: now) }
        var habit = Habit(title: "Write before work", unit: "min", symbol: .pencil, tint: .green,
                          goal: .init(from: day(-42), target: 30))
        for i in 0...42 where (i % 7 < 4 && i != 8 && i != 16) || i == 12 {
            habit = try habit.recording(day: day(-i), amount: 30, now: now)
        }
        try model.db.save(habit)
        let pages = OutcomeGoal.Target(name: long ? "사진가와 편집자가 함께 고른 페이지와 최종 승인 사진 수" : "Pages ready for print",
                                       to: 80, unit: "pages")
        let drafts = OutcomeGoal.Target(name: "Writing days", source: .habit, to: 36, habitID: habit.id)
        let prints = OutcomeGoal.Target(name: "Approved proofs", source: .tasks, to: 6, tag: "proof")
        var goal = OutcomeGoal(title: long ? "한강 주변 주민들의 이야기와 사진을 기록하고 완성된 첫 번째 사진집을 출판하기" : "Publish the field journal",
                               why: "Put a finished copy in the hands of everyone we interviewed.",
                               start: day(-42), end: day(17), targets: [pages, drafts, prints])
        for (ago, number) in [(39, 4), (33, 16), (21, 29), (17, 38), (12, 46), (8, 50), (3, 58), (0, 60)] {
            let entry = OutcomeGoal.CheckIn(day: day(-ago), note: ago == 0 ? "The river section is ready. Next, check the captions." : "",
                                             outlook: ago == 0 ? .confident : nil, readings: [.init(pages.id, number)])
            goal = try goal.checkingIn(entry, now: now)
        }
        for i in 0..<6 {
            var work = WorkItem(title: ["Opening spread", "The river path", "Ferry interview", "The footbridge", "North bank", "Closing notes"][i])
            work.tags = ["proof"]
            work.createdAt = day(-42)
            work.completedAt = day(-40 + 7 * i)
            try model.db.storeTask(work)
        }
        try model.db.save(goal)
        let rate = OutcomeGoal.Target(name: "Delivery time", from: 12, to: 4, unit: "days")
        var next = OutcomeGoal(title: "Shorten editing time", start: day(-30), end: day(29), targets: [rate])
        next = try next.checkingIn(.init(day: day(-7), note: "A second pass took longer than expected.", outlook: .uncertain,
                                         readings: [.init(rate.id, 9)]), now: now)
        try model.db.save(next)
        let focus = OutcomeGoal.Target(name: "Studio hours", source: .focus, to: 1200)
        try model.db.save(OutcomeGoal(title: "Practice lettering", start: day(-1), end: day(58), targets: [focus]))
        let places = OutcomeGoal.Target(name: "Studios", to: 12)
        let done = try OutcomeGoal(title: "Visit twelve studios", start: day(-59), end: day(-3), targets: [places])
            .checkingIn(.init(day: day(-5), outlook: .confident, readings: [.init(places.id, 12)]), now: now)
        try model.db.save(done)
        model.reload()
    }

    static func goalPane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        if name == "goalsWidget" { return (AnyView(WidgetCard(module: BoardItem(.goals))), NSSize(width: 292, height: 270)) }
        if name == "goalNew" { return (AnyView(GoalEditor()), .zero) }
        guard let goal = model.items(OutcomeGoal.self).first(where: { $0.targets.count == 3 }) else { return nil }
        let progress = GoalProgress(goal, now: model.now, tasks: model.tasks, sessions: model.items(FocusSession.self),
                                    projects: model.projects, habits: model.items(Habit.self))
        switch name {
        case "goalEdit": return (AnyView(GoalEditor(original: goal)), .zero)
        case "goalCheck": return (AnyView(GoalCheckIn(progress: progress)), .zero)
        case "goalMeasure": return (AnyView(GoalMeasureEditor(original: goal.targets[0], fixed: true) { _ in }), .zero)
        case "goalRecords": return (AnyView(GoalEvidence(progress: progress, reading: progress.readings[2])), .zero)
        default: return nil
        }
    }
}
#endif
