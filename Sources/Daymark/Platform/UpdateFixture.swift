#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum UpdateFixture {
    @discardableResult
    static func install(_ model: Workspace, long: Bool) throws -> UUID? {
        guard model.isPreview else { return nil }
        if let topic = model.items(DecisionAudience.self).first { return topic.id }
        let updates = DecisionUpdateService(database: model.db)
        let decisions = DecisionService(database: model.db)
        let current = min(model.now, Date())
        func day(_ n: Int) -> Date { Planner().addingDays(n, to: current) }
        func decide(_ topic: String, _ title: String, _ offset: Int, _ previous: Note? = nil) throws -> Note {
            var draft = DecisionDraft(replacing: previous)
            draft.topic = topic
            draft.title = title
            draft.rationale = "Keep the route clear during repairs."
            return try decisions.apply(decisions.preview(draft), now: day(offset)).note
        }
        let topic = long ? "지역 청년 자원봉사팀을 위한 토요일 아침 정화 활동 모임 장소와 안전 안내" : "Saturday cleanup"
        let v1 = try decide(topic, "Meet at the west gate at 9 am.", -18)
        let v2 = try decide(topic, "Meet by the ticket office at 9 am.", -12, v1)
        let v3 = try decide(topic, long ? "동문 쪽의 새 도서관 앞 광장으로 오전 열 시에 모여 주세요. 비가 오면 안쪽에서 기다려 주세요." : "Meet at the east gate at 10 am.", -5, v2)
        let contact = PersonRecord(name: long ? "서울시립미술관 프로그램 담당자 김민경" : "Mina Han",
                                   role: long ? "청년 자원봉사팀 일정 담당" : "Coordinator", context: "PRIVATE_CONTEXT")
        try model.db.save(contact)
        func participant(_ change: DecisionUpdateService.Change, _ id: UUID) throws -> UUID {
            _ = try updates.apply(change, to: updates.board(id))
            guard let member = try updates.board(id).rows.last?.id else { throw DaymarkError("Missing participant") }
            return member
        }
        func record(_ member: UUID, _ note: Note, _ state: DecisionAudience.State, _ offset: Int) throws {
            guard let id = note.decision?.seriesID else { throw DaymarkError("Missing decision") }
            _ = try updates.apply(.record(member: member, version: note.id, state: state, day: day(offset),
                                           reason: state == .unnecessary ? "Covering the second shift" : ""), to: updates.board(id))
        }
        let lead = try participant(.link(UpdateContact(contact)), v1.id)
        try record(lead, v1, .acknowledged, -17)
        let lee = try participant(.include("Jae Lee"), v1.id)
        try record(lee, v2, .told, -11)
        try record(lee, v3, .told, -4)
        let driver = try participant(.include("Driver"), v1.id)
        try record(driver, v1, .acknowledged, -17)
        try record(driver, v2, .acknowledged, -8)
        try record(driver, v3, .acknowledged, -4)
        _ = try participant(.include("Park staff"), v1.id)
        let second = try participant(.include("Afternoon team"), v1.id)
        try record(second, v1, .told, -17)
        try record(second, v3, .unnecessary, -3)
        let pickup = try decide("Rain gear", "Collect ponchos from the visitor center.", -8)
        let staff = try participant(.include("Park staff"), pickup.id)
        try record(staff, pickup, .told, -6)
        _ = try participant(.include("Greeters"), pickup.id)
        _ = try decide("Lunch", "Reserve the pavilion.", -11)
        model.reload()
        return v1.id
    }

    static func route(_ name: String, model: Workspace) {
        let series = model.items(DecisionAudience.self).first { $0.members.count == 5 }?.id
        model.go(.updates, id: name == "updatesGrid" ? series : nil)
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        if name == "updatesCards" {
            let item = BoardItem(.updates)
            let views = VStack(spacing: 12) {
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .glance).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .updateReplies, size: .glance).frame(width: 234).panel(padding: 12)
                }
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .standard).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .updateReplies, size: .standard).frame(width: 234).panel(padding: 12)
                }
                WidgetBody(item: item, style: .standard, size: .wide).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(views), .zero)
        }
        guard let series = model.items(DecisionAudience.self).first(where: { $0.members.count == 5 })?.id,
              let board = try? DecisionUpdateService(database: model.db).board(series),
              let lead = board.rows.first, let current = board.current else { return nil }
        let action: UpdateAction
        switch name {
        case "updatesChange": action = .entry(lead, current)
        case "updatesAdd": action = .add
        case "updatesAccess": action = .privacy
        default: return nil
        }
        return (AnyView(DecisionUpdateSheet(board: board, action: action)), .zero)
    }
}
#endif
