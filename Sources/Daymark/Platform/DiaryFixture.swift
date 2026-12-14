#if DEBUG
import DaymarkCore
import SwiftUI

@MainActor
enum DiaryFixture {
    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview else { throw DaymarkError("Diary fixtures are only available in a preview.") }
        let calendar = Calendar.current
        let date = calendar.startOfDay(for: model.now)
        let now = calendar.date(bySettingHour: 14, minute: 15, second: 0, of: date) ?? model.now
        model.now = now
        var portrait = WorkItem(title: "Choose three portraits for the print review")
        portrait.completedAt = date.addingTimeInterval(10 * 3600 + 15 * 60)
        guard let chosen = DiaryMoment(task: portrait) else { throw DaymarkError("Missing preview task.") }
        var upcoming = WorkItem(title: "Talk through paper samples with the printmaker")
        upcoming.day = date
        upcoming.minute = 16 * 60
        var earlier = DiaryEntry(day: calendar.date(byAdding: .day, value: -7, to: date) ?? date)
        earlier.title = "A second look"
        earlier.text = "The last ferry was almost empty. I want to see how the grain in the portraits looks on paper."
        _ = try DiaryDraft(earlier).commit(in: model.db)
        for offset in [-6, -4, -1, 0] {
            guard let day = calendar.date(byAdding: .day, value: offset, to: date) else { continue }
            var value = DiaryEntry(day: day)
            switch offset {
            case -6: value.title = "Where the boats turn"
            case -4: value.title = "A line of blue tape"
            case -1: value.title = "The first proof"
            default:
                value.title = long ? String(repeating: "인쇄소와 편집자의 늦은 겨울 저녁 기록 ", count: 4) : "Three faces from the ferry"
                try value.append("""
                I laid all twelve prints along the windowsill this morning. The three I kept coming back to were the ones where nobody was looking at the camera.

                I’m taking them to the printmaker at four. I want to ask about the paper that felt a little like the back of an old postcard.
                """, sources: [chosen.link])
                if long { value.text += String(repeating: "\n\n사진 한 장을 놓고 오래 이야기했다. 이 종이는 어디에서 왔을까? 👩🏽‍💻", count: 45) }
            }
            if offset == -4 { _ = try DiaryDraft(value).checkpoint(in: model.db) }
            else { _ = try DiaryDraft(value).commit(in: model.db) }
        }
        let profile = AgentProfile(name: long ? String(repeating: "편집 검토용 프린터 설정 ", count: 5) : "Studio Mac",
                                   provider: .omlx, model: long ? String(repeating: "long-", count: 34) : "local-writer")
        try model.db.save(profile)
        try model.db.save(portrait)
        try model.db.save(upcoming)
        model.reload()
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, CGSize)? {
        let book = model.diaryNotebook
        book.open(model.now, in: model)
        switch name {
        case "diaryWidget", "diaryWide", "diaryMini":
            let width: CGFloat = name == "diaryWide" ? 566 : name == "diaryWidget" ? 308 : 270
            return (AnyView(WidgetCard(module: BoardItem(.diary))), CGSize(width: width, height: 270))
        case "diaryFind": return (AnyView(DiaryFindSheet { _, _ in }), .zero)
        default:
            let timeline = book.timeline(in: model)
            book.selected = Array(timeline.happened.prefix(1)) + Array(timeline.earlier.prefix(1))
            let card = DiaryCompanionSheet(book: book, timeline: timeline, inserted: {}, previewName: name)
            return (AnyView(card), .zero)
        }
    }

    static func prepare(_ writer: DiaryWriter, preview: String, in model: Workspace) {
        guard model.isPreview else { return }
        if ["diaryPreview", "diaryReply", "diaryEdit"].contains(preview) {
            writer.example()
            if preview != "diaryPreview" { writer.exampleResponse() }
            if preview == "diaryEdit", let first = writer.suggestions.first { writer.edit(first) }
        }
        if preview == "diaryModel" || preview == "diaryRequest" {
            if let profile = model.items(AgentProfile.self).first {
                writer.profileID = profile.id
                writer.style = .compare
                writer.stage = .model
                if preview == "diaryRequest" { writer.preview(profile) }
            }
        }
        if preview == "diaryPrompts" { writer.local() }
    }
}
#endif
