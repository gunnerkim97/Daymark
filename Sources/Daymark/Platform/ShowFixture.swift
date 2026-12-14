#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor
enum ShowFixture {
    static func screening(day: Date, long: Bool = false) -> ShowOrder {
        let title = long ? "토요일 저녁 독립 다큐멘터리 상영회 및 감독과의 대화 / Independent cinema collective" : "Riverside film club"
        let cues = [
            ShowCue("House welcome", seconds: 180, speaker: "Jisu"),
            ShowCue(long ? "감독과의 대화와 촬영 현장에서 전하는 이야기 / A conversation with the director and crew" : "Director interview",
                    seconds: 780, speaker: long ? "조민아 감독과 영화제 기록 영상 촬영팀" : "Mina Cho",
                    direction: long ? "객석에서 질문을 받을 수 있도록 마이크 두 개를 미리 준비해 주세요. Pass both microphones to the front row before the questions begin." : "Hand the second microphone to the aisle host."),
            ShowCue("Audience questions", seconds: 600, minimum: 300, speaker: "Jisu"),
            ShowCue("Reset the room", seconds: 240, minimum: 120, speaker: "Stage crew"),
            ShowCue(long ? "독립 다큐멘터리 달빛이 물든 항구의 하루 상영 / Moonlit Harbour" : "Moonlit Harbour", seconds: 1500, fixedMinute: 1170, speaker: "Projection"),
            ShowCue("Closing remarks", seconds: 300, minimum: 120, speaker: "Mina Cho")
        ]
        return ShowOrder(plan: ShowPlan(title: title, day: day, minute: 1140, finishMinute: 1200, cues: cues))
    }

    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.items(ShowOrder.self).isEmpty else { return }
        let service = ShowService(database: model.db)
        let day = Calendar.current.startOfDay(for: model.now)
        let show = screening(day: day, long: long)
        var second = screening(day: Planner().addingDays(1, to: day), long: long)
        if !long { second.plan.title = "Encore screening" }
        try service.save(second, replacing: nil)
        let start = try show.plan.schedule().start
        let practice = start.addingTimeInterval(-7200)
        var run = try service.start(second, rehearsal: true, at: practice)
        var time = practice
        for (i, seconds) in [143, 869, 507, 240, 1500, 212].enumerated() {
            if i == 1 {
                run = try service.toggleHold(run, at: time.addingTimeInterval(21))
                run = try service.toggleHold(run, at: time.addingTimeInterval(61))
            }
            time = time.addingTimeInterval(Double(seconds))
            if let next = try service.advance(run, at: time) { run = next }
        }
        var draft = ShowOrder(plan: ShowPlan(title: "Studio open house", day: day, minute: 870, cues: [
            ShowCue("Opening", seconds: 240), ShowCue("Gallery tour", seconds: 720, minimum: 600),
            ShowCue("Talk with the artists", seconds: 1200, fixedMinute: 890)
        ]))
        draft.needsReview = true
        try service.save(draft, replacing: nil)
        try service.save(show, replacing: nil)
        let scene = ProcessInfo.processInfo.environment["DAYMARK_SHOW_SCENE"]
        var now = start.addingTimeInterval(23 * 60)
        if scene != "plan" {
            let opening = try service.start(show, rehearsal: false, at: start)
            if let current = try service.advance(opening, at: start.addingTimeInterval(180)) {
                if scene == "hold" {
                    try service.toggleHold(current, at: start.addingTimeInterval(16 * 60))
                    now = now.addingTimeInterval(120)
                } else if scene == "cut", let changes = ShowRecovery(live: current, at: now) {
                    let revised = try service.apply(changes, at: now)
                    try service.advance(revised, at: now)
                    now = now.addingTimeInterval(47)
                }
            }
        }
        model.showFixtureTime = now
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        if name == "showDraft" {
            model.go(.show, id: model.items(ShowOrder.self).first(where: \.needsReview)?.id)
        } else if let order = model.items(ShowOrder.self).first(where: { !$0.history.isEmpty }) {
            if name == "showHistory", let run = order.history.first {
                model.go(.show, id: order.id, section: .showHistory(run.id))
            } else { model.go(.show, id: order.id) }
        } else { model.go(.show) }
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        let order = model.items(ShowOrder.self).first { !$0.history.isEmpty }
        switch name {
        case "showMini": return (AnyView(ShowPanel(open: {})), ShowPanel.size)
        case "showCard", "showWide":
            return (AnyView(WidgetCard(module: BoardItem(.show))), NSSize(width: name == "showCard" ? 270 : 602, height: 270))
        case "showCuts":
            guard let live = model.liveShow, let preview = ShowRecovery(live: live, at: model.showNow) else { return nil }
            return (AnyView(ShowCutReview(preview: preview)), .zero)
        case "showDelay":
            guard let plan = try? order?.plan.schedule() else { return nil }
            return (AnyView(ShowDelayTrial(schedule: plan, cue: plan.rows[1].id, minutes: 9)), .zero)
        case "showStart":
            guard let order else { return nil }
            return (AnyView(ShowStart(order: order)), .zero)
        case "showNew": return (AnyView(ShowEditor(original: nil)), .zero)
        case "showPaste": return (AnyView(ShowEditor(original: nil, paste: true)), .zero)
        case "showEditor": return (AnyView(ShowEditor(original: order, selected: order?.plan.cues[2].id)), .zero)
        default: return nil
        }
    }
}
#endif
