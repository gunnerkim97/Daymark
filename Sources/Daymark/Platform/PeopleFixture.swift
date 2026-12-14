#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor
enum PeopleFixture {
    static func person(_ model: Workspace) -> PersonRecord? {
        model.items(PersonRecord.self).first { $0.tint == .coral }
    }

    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.items(PersonRecord.self).isEmpty else { return }
        func date(_ offset: Int) -> Date { Planner().addingDays(offset, to: model.now) }
        let service = PeopleService(database: model.db)
        let story = long
            ? "첫 번째 교정본의 색상과 인터뷰 내용을 검토하고 다음 주에 전달할 전시 사진 여덟 장의 캡션을 확정하기"
            : "Send the eight-page proof"
        var mina = PersonRecord(name: long ? "민아 김 인쇄 및 이미지 제작 총괄 디렉터" : "Mina Kim",
                                role: long ? "현장 촬영과 도심지 인터뷰 프로젝트를 맡은 독립출판사 편집장" : "Editor at Field Journal",
                                context: long ? String(repeating: "한강변 산책 기사 및 인터뷰 녹취록을 함께 편집합니다. ", count: 5)
                                              : "Mina is editing the river essay. She prefers printed proofs for the final color pass.",
                                tint: .coral, cadence: 14, nextContact: date(1), added: date(-52))
        try mina.log(.init(day: date(-19), channel: .email, text: "The first edition will have a run of 350 copies."))
        try mina.log(.init(day: date(-8), channel: .call, text: "Show one location per spread. Hold the last page for the evening walk."))
        try mina.log(.init(day: date(-3), channel: .meeting, text: long
                           ? String(repeating: "다음 주 제작 회의에서 인터뷰 사진 설명을 확정하기로 했습니다. ", count: 8)
                           : "We chose the ferry photograph for the cover. Bring both paper samples to the studio."))
        var closed = PersonRecord.FollowUp("Confirm the print run", direction: .waiting, due: date(-4))
        closed.resolve(true, now: date(-5))
        var linked = PersonRecord.FollowUp("Review the interview transcript", direction: .promised, due: date(3))
        let work = model.tasks.filter { !$0.isDone }
        linked.taskID = (work.first { $0.title.localizedStandardContains("interview") } ?? work.first)?.id
        mina.followUps = [.init(story, direction: .promised, due: date(-1)),
                          .init("Approval for the ferry caption", direction: .waiting, due: date(0)),
                          linked, closed]
        mina.taskIDs = Array(work.filter { $0.id != linked.taskID }.prefix(2)).map(\.id)
        var draft = MeetingDraft(day: date(-3))
        draft.title = "Cover and proof review"
        let first = MeetingAction(title: "Compare the new paper samples", owner: "Studio", deadline: date(1))
        draft.meeting.actions = [first,
            MeetingAction(title: "Choose the opening photo", owner: "Mina", deadline: date(2)),
            MeetingAction(title: "Review the interview transcript", owner: "Editorial", deadline: date(3))]
        let meetings = MeetingService(database: model.db)
        let note = try meetings.apply(meetings.preview(draft), creating: [first.id]).note
        mina.noteIDs = [note.id] + Array(model.items(Note.self).filter { $0.id != note.id }.prefix(1)).map(\.id)
        try service.save(mina, replacing: nil)
        let rows: [(String, String, PersonRecord.Tint, Int?)] = [
            ("Jun Park", "Print studio", .teal, 1), ("Ada Young", "Artist", .violet, 0),
            ("Sam Lee", "Gallery manager", .blue, 3), ("Erin Clark", "Photographer", .orange, 6),
            ("Alex Chen", "Mentor", .green, 4), ("Noah Cruz", "Sound editor", .violet, nil),
            ("Nadia Bell", "Studio manager", .orange, 4), ("Yuna Jin", "Researcher", .teal, 4)
        ]
        for (index, row) in rows.enumerated() {
            var person = PersonRecord(name: row.0, role: row.1, tint: row.2, nextContact: row.3.map(date))
            if index == 0 {
                person.followUps = [.init("Paper samples", direction: .waiting, due: date(0))]
            } else if index == 3 {
                person.followUps = [.init("Send the opening photograph", direction: .promised, due: date(2))]
            }
            try service.save(person, replacing: nil)
        }
        model.reload()
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        switch name {
        case "peopleCard", "peopleWide", "peopleMini":
            let width: CGFloat = name == "peopleMini" ? 270 : name == "peopleWide" ? 602 : 292
            return (AnyView(WidgetCard(module: BoardItem(.people))), NSSize(width: width, height: 270))
        case "peopleNew": return (AnyView(PersonEditor(original: nil) { _ in }), .zero)
        default: break
        }
        guard let value = person(model) else { return nil }
        switch name {
        case "peoplePrep": return (AnyView(PeoplePreparation(person: value) { _ in }), .zero)
        case "peopleLog": return (AnyView(PeopleConversationEditor(person: value, original: nil)), .zero)
        case "peopleEdit": return (AnyView(PersonEditor(original: value) { _ in }), .zero)
        case "peopleFollowUp":
            return (AnyView(PeopleFollowUpEditor(person: value, original: value.followUps.first, direction: .promised)), .zero)
        case "peopleActions":
            guard let id = value.noteIDs.first, let note = model.item(Note.self, id: id),
                  let plan = try? PeopleMeetingPlan(person: value, note: note, tasks: model.tasks) else { return nil }
            return (AnyView(PeopleMeetingReview(plan: plan)), .zero)
        case "peoplePicker": return (AnyView(PeopleLinkPicker(person: value, followUp: nil)), .zero)
        case "peopleLinks", "peopleHistory":
            let report = PeopleReport(people: [value], now: model.now)
            let row = PeopleDetail(row: report.rows[0], today: report.today, filter: .all, day: report.today,
                                   present: { _ in }, remove: {}, tab: name == "peopleLinks" ? .links : .conversations)
            return (AnyView(row.padding(17)), NSSize(width: 570, height: 720))
        default: return nil
        }
    }
}
#endif
