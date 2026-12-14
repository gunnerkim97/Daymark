#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum DaysFixture {
    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.daysPlans.isEmpty else { return }
        let planner = Planner()
        var plan = TogetherPlan.sixDays(after: planner.addingDays(28, to: model.now))
        if long {
            plan.title = "우리 가족과 친구들이 모두 함께 떠나는 제주도 가을 사진 여행과 휴가 계획"
            plan.people[0].name = "도서관 주말 근무 담당자와 함께 여행하는 사람"
            plan.people[1].name = "독립 출판 디자인 작업을 맡은 친구"
        }
        if ProcessInfo.processInfo.environment["DAYMARK_DAYS_GROUP"] == "1" {
            plan.count = 31
            plan.length = 11
            plan.people.append(contentsOf: ["Night shift", "함께 여행하는 가족", "Weekdays off", "Guest"].map { TogetherPerson($0) })
            plan.people[2].week = [.work, .work, .free, .free, .busy, .work, .work]
            plan.people[4].week = [.work, .free, .free, .free, .free, .free, .work]
            plan.people[5].week = Array(repeating: .unknown, count: 7)
        }
        let start = planner.addingDays(2, to: plan.first)
        var fixed = WorkItem(title: "Installation")
        fixed.day = planner.addingDays(1, to: plan.first)
        fixed.minute = 660
        fixed.duration = 90
        var task = WorkItem(title: long ? "다음 전시를 준비하기 위해 액자 견적과 전시장 조명 계획을 검토하고 승인하기" : "Approve the gallery estimate")
        task.day = planner.addingDays(4, to: plan.first)
        task.minute = 600
        task.duration = 75
        var due = WorkItem(title: "Send the proofs")
        due.day = planner.addingDays(-1, to: plan.first)
        due.deadline = planner.addingDays(5, to: plan.first)
        plan.protectedIDs.insert(fixed.id)
        plan.pins = [.init(start: plan.first), .init(start: start, preferred: true)]
        try model.db.transaction {
            try model.db.save(fixed)
            try model.db.save(task)
            try model.db.save(due)
            _ = try TogetherService(model.db).save(plan, replacing: nil)
        }
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        let plan = model.daysPlans.first
        let selection = plan?.pins.last?.start
        switch name {
        case "daysImpact": model.go(.days, id: plan?.id, date: selection, section: .daysImpact)
        case "daysCompare": model.go(.days, id: plan?.id, section: .daysCompare)
        case "daysPlans": model.go(.days, section: .daysPlans)
        default: model.go(.days, id: plan?.id, date: selection)
        }
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        if name == "daysSettings" {
            return (AnyView(ModulePreview(module: .days).frame(width: 280, height: 105).padding(16)), .zero)
        }
        let item = BoardItem(.days)
        if name == "daysCards" {
            let cards = VStack(spacing: 12) {
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .glance).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .daysPins, size: .glance).frame(width: 234).panel(padding: 12)
                }
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .standard).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .daysPins, size: .standard).frame(width: 234).panel(padding: 12)
                }
                WidgetBody(item: item, style: .daysPins, size: .wide).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(cards), .zero)
        }
        if name == "daysLarge" {
            let cards = HStack(spacing: 12) {
                WidgetBody(item: item, style: .daysPins, size: .tall).frame(width: 234).panel(padding: 12)
                WidgetBody(item: item, style: .standard, size: .large).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(cards), .zero)
        }
        if name == "daysParty" {
            var plan = TogetherPlan(first: Planner().addingDays(13, to: model.now))
            plan.count = 31
            plan.length = 11
            plan.people = ["You", "Partner", "Long collaborative working pattern", "함께 여행할 친구와 가족", "Night shift", "Guest"].map {
                TogetherPerson($0, allowance: 6)
            }
            plan.people[4].week = [.work, .work, .free, .free, .busy, .work, .work]
            plan.people[5].week = Array(repeating: .unknown, count: 7)
            return (AnyView(DaysTogetherEditor(plan, tab: .marks)), .zero)
        }
        if name == "daysTrial" { return (AnyView(DaysTogetherEditor(.sixDays(after: model.now), tab: .marks)), .zero) }
        guard let first = model.daysPlans.first else { return nil }
        switch name {
        case "daysEditor": return (AnyView(DaysTogetherEditor(first, replacing: first)), .zero)
        case "daysPeople": return (AnyView(DaysTogetherEditor(first, replacing: first, tab: .people)), .zero)
        case "daysOff":
            let db = model.db
            let draft = TogetherPlan.sixDays(after: Planner().addingDays(112, to: model.now))
            guard let hours = try? db.transaction({ () -> TogetherService.HoursReview in
                let saved = try TogetherService(db).save(draft, replacing: nil)
                try db.save(WorkHours())
                return try TogetherService(db).reviewHours(saved, start: saved.first, context: .init())
            }) else { return nil }
            model.reload()
            return (AnyView(DaysOffSheet(review: hours)), .zero)
        case "daysReview":
            guard let start = first.pins.last?.start,
                  let review = try? TogetherService(model.db).review(first, start: start, context: model.daysContext([first])) else { return nil }
            return (AnyView(DaysReviewSheet(review: review)), .zero)
        default: return nil
        }
    }
}
#endif
