#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum ErrandFixture {
    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.items(DispatchPlan.self).isEmpty else { return }
        let service = ErrandService(database: model.db)
        let day = Planner().addingDays(26, to: model.now)
        var collect = WorkItem(title: long ? "제본 사양과 인쇄 상태를 확인하고 교정쇄와 표지 샘플을 받기" : "Collect the cotton paper proof")
        collect.duration = 20
        try model.db.storeTask(collect)
        var deliver = WorkItem(title: "Give Hana the proofs for review")
        deliver.duration = 15
        deliver.waitsFor = [collect.id]
        try model.db.storeTask(deliver)
        let printShop = ErrandStop(place: long ? "성수동 활판 인쇄소에서 교정쇄와 표지 샘플 받기" : "River print shop",
                                   service: 20, first: .init(585, 720), second: .init(780, 990), taskID: collect.id)
        let supplies = ErrandStop(place: long ? "서촌 문구점에서 종이와 색연필 사기" : "Paper & ink", service: 10,
                                  first: .init(540, 690), optional: true)
        let gallery = ErrandStop(place: long ? "경복궁 옆 전시장에서 편집장과 교정쇄 검토" : "Gallery office",
                                 service: 15, first: .init(640, 690), after: printShop.id, taskID: deliver.id)
        let plan = DispatchPlan(title: long ? "작은 섬의 마지막 등대 사진전 납품 및 시안 검토 일정" : "Gallery delivery",
                                day: day, origin: long ? "한강 남쪽 이태원 작업실" : "Studio", leave: 561,
                                due: 714, defaultTravel: 15, waitLimit: 80, stops: [printShop, gallery, supplies],
                                travel: [.init(from: printShop.id, to: supplies.id, minutes: 20),
                                         .init(from: supplies.id, to: printShop.id, minutes: 38),
                                         .init(from: supplies.id, to: gallery.id, minutes: 9),
                                         .init(from: gallery.id, to: nil, minutes: 18)])
        try service.save(plan)
        var run = DispatchPlan(title: long ? "낡은 인화지와 액자용 유리 수령" : "Frame collection",
                               day: Planner().addingDays(1, to: day), origin: "Woodshop", leave: 600,
                               due: 730, defaultTravel: 20, stops: [
                                .init(place: long ? "한옥마을 맞은편 골목의 새 액자 공방" : "Corner frame shop", service: 10),
                                .init(place: "Glassworks", service: 15)
                               ])
        run.useWorkHours = false
        let saved = try service.save(run)
        let route = try saved.solve(tasks: model.db.all(WorkItem.self)).best
        if let route {
            let preview = try service.review(saved, route: route)
            try service.reserve(preview)
        }
        let late = DispatchPlan(title: "Market pickup", day: Planner().addingDays(2, to: day),
                                origin: "Studio", leave: 720, due: 805, defaultTravel: 20,
                                stops: [.init(place: "Old market", service: 25, first: .init(480, 735), second: .init(810, 960))])
        try service.save(late)
        model.reload()
    }

    static func ordered(_ model: Workspace) -> [DispatchPlan] {
        model.items(DispatchPlan.self).sorted { $0.day < $1.day }
    }

    static func route(_ name: String, model: Workspace) {
        let plans = ordered(model)
        switch name {
        case "dispatchList": model.go(.dispatch, section: .dispatchTrips)
        case "dispatchMiss": model.go(.dispatch, id: plans.last?.id)
        case "dispatchReserved": model.go(.dispatch, id: plans.first { $0.booking != nil }?.id)
        case "dispatchVisit":
            if let plan = plans.first, let stop = plan.stops.first {
                model.go(.dispatch, id: plan.id, section: .dispatchVisit(stop.id))
            } else { model.go(.dispatch) }
        default: model.go(.dispatch, id: plans.first?.id)
        }
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        if name == "dispatchCards" {
            let item = BoardItem(.dispatch)
            let card = VStack(spacing: 12) {
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .glance).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .dispatchTrips, size: .glance).frame(width: 234).panel(padding: 12)
                }
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .standard).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .dispatchTrips, size: .standard).frame(width: 234).panel(padding: 12)
                }
                WidgetBody(item: item, style: .standard, size: .wide).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(card), .zero)
        }
        if name == "dispatchNew" { return (AnyView(DispatchPlanEditor(nil, day: model.now)), .zero) }
        guard let first = ordered(model).first, let stop = first.stops.first else { return nil }
        switch name {
        case "dispatchDeadline":
            guard let late = ordered(model).last, let end = try? late.solve(tasks: model.tasks).suggestedFinish else { return nil }
            return (AnyView(DispatchPlanEditor(late, day: model.now, suggestedFinish: end)), .zero)
        case "dispatchCopy":
            guard let copy = try? first.newDraft(on: Planner().addingDays(1, to: first.day)) else { return nil }
            return (AnyView(DispatchPlanEditor(nil, day: model.now, draft: copy)), .zero)
        case "dispatchEdit": return (AnyView(DispatchPlanEditor(first, day: model.now)), .zero)
        case "dispatchTravel": return (AnyView(DispatchPlanEditor(first, day: model.now, tab: .travel)), .zero)
        case "dispatchStops": return (AnyView(DispatchPlanEditor(first, day: model.now, tab: .stops)), .zero)
        case "dispatchHours": return (AnyView(ErrandStopEditor(value: stop, plan: first) { _ in }), .zero)
        case "dispatchReview":
            guard let route = try? first.solve(tasks: model.tasks).best else { return nil }
            return (AnyView(ErrandReserveSheet(plan: first, route: route)), .zero)
        default: return nil
        }
    }
}
#endif
