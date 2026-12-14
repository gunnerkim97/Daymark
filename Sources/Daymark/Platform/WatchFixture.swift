#if DEBUG
import AppKit
import DaymarkCore
import SwiftUI

@MainActor enum WatchFixture {
    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.items(WatchEntry.self).isEmpty else { return }
        let work = WatchService(database: model.db)
        let now = model.now
        let task = WorkItem(title: long ? "인쇄소에 예상 배송 기간과 변경된 소량 인쇄 비용을 다시 확인하기" : "Confirm the print quote")
        try model.db.storeTask(task)
        let old = "Print 120 copies on uncoated paper."
        let new = "Print 180 copies on uncoated paper."
        let korean = "서울 근교의 강변과 작은 항구를 담은 현장 가이드   최종 감리 요청 및 납품 일정 확인"
        var brief = Note(title: long ? korean : "River atlas print brief", body: """
        Paper and binding
        \(old)
        Deliver the proof on Tuesday.
        Include a gatefold map.
        Keep the cover matte.
        """)
        brief.taskID = task.id
        try model.db.save(brief)
        let one = try work.capture(work.prepare(.library(brief.id)), now: now.addingTimeInterval(-86_400 * 6))
        var question = ResearchQuestion(title: long ? "초판을 얼마나 인쇄해야 오래된 거래처들의 선주문 물량을 모두 소화할 수 있을까요?" : "How many copies can we pre-sell?")
        question.sourceIDs = [brief.id]
        let highlight = try ResearchHighlight(source: brief, range: (brief.body as NSString).range(of: old))
        let other = try ResearchHighlight(source: brief, range: (brief.body as NSString).range(of: "matte"))
        question.highlights = [highlight, other]
        if long {
            for quote in ["Paper and binding", "Tuesday", "gatefold map", "Keep the cover matte."] {
                question.highlights.append(try ResearchHighlight(source: brief, range: (brief.body as NSString).range(of: quote)))
            }
        }
        try model.db.save(question)
        var draft = DecisionDraft(evidence: [brief])
        draft.topic = "Production"
        draft.title = "Reserve the smaller press"
        draft.rationale = "The first edition fits in one short run."
        let decisions = DecisionService(database: model.db)
        _ = try decisions.apply(decisions.preview(draft))
        brief.body = """
        Paper and binding
        \(new)
        Deliver the proof on Friday.
        Include a gatefold map.
        Keep the cover matte.
        Pack books in boxes of twelve.
        """
        try model.db.save(brief)
        let two = try work.capture(work.prepare(.library(brief.id), for: one), now: now.addingTimeInterval(-86_400))
        _ = try work.review(work.open(two), change: 1, reviewed: true,
                            task: WatchTaskDraft(title: long ? "금요일에 최종 인쇄 샘플을 받아 디자이너와 검토할 수 있도록 일정을 변경하기" : "Move proof review to Friday"))
        let folder = model.db.url.deletingLastPathComponent().resolvingSymlinksInPath()
        let file = folder.appendingPathComponent("Field recording notes.md")
        try Data("Open at 9.\nAsk for ambient sound.\nClosing credits".utf8).write(to: file)
        let initial = try work.capture(work.prepare(.file(file)), now: now.addingTimeInterval(-86_400 * 3))
        let location = WorkItem(title: "Confirm the venue opening time")
        try model.db.storeTask(location)
        let view = try work.open(initial)
        guard let line = view.newLines.first else { throw DaymarkError("Missing Watchlist fixture line.") }
        let first = try work.link(initial, task: location.id, linked: true,
                                  line: WatchTaskAnchor(version: view.version, line: line))
        try Data("Open at 10.\nClosing credits\nAsk for ambient sound.\n".utf8).write(to: file)
        let latest = try work.capture(work.prepare(.file(file), for: first), now: now.addingTimeInterval(-5_400))
        try FileManager.default.removeItem(at: file)
        let audio = WorkItem(title: "Book a recording slot")
        try model.db.storeTask(audio)
        _ = try work.link(latest, task: audio.id, linked: true)
        let note = Note(title: "전시 안내문과 관람 동선", body: "금요일 저녁 6시에 환영 행사를 시작합니다.")
        try model.db.save(note)
        _ = try work.capture(work.prepare(.library(note.id)), now: now.addingTimeInterval(-1_600))
        model.reload()
    }

    static func route(_ name: String, model: Workspace) {
        let shelf = WatchShelf(model)
        if name == "watchTasks" { model.go(.watchlist, section: .watchTasks); return }
        if name == "watchPending" { model.go(.watchlist, section: .watchPending); return }
        guard let first = shelf.pending.first(where: { $0.entry.noteID != nil }) else {
            model.go(.watchlist)
            return
        }
        switch name {
        case "watchReview": model.openWatch(first.entry)
        case "watchCitation":
            if let source = first.entry.noteID,
               let question = model.items(ResearchQuestion.self).first(where: { $0.sourceIDs.contains(source) }),
               let mark = question.highlights.first { model.go(.research, id: question.id, section: .researchHighlight(mark.id)) }
        case "watchBaseline": model.openWatch(first.entry, version: first.entry.versions.first)
        case "watchFile":
            if let file = shelf.sources.first(where: \.file) { model.openWatch(file.entry) }
        case "watchAdded": model.openWatch(first.entry, change: 2)
        default: model.go(.watchlist)
        }
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        let first = WatchShelf(model).pending.first { $0.entry.noteID != nil }
        if name == "watchCapture" { return (AnyView(WatchCaptureSheet(entry: nil)), .zero) }
        if name == "watchProposal", let entry = first?.entry, let id = entry.noteID,
           var note = model.item(Note.self, id: id) {
            note.body = note.body.replacingOccurrences(of: "180 copies", with: "240 copies")
            try? model.db.save(note)
            model.reload()
            return (AnyView(WatchCaptureSheet(entry: entry)), .zero)
        }
        if name == "watchCards" {
            let item = BoardItem(.watchlist)
            let surface = VStack(spacing: 12) {
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .glance).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .watchTasks, size: .glance).frame(width: 234).panel(padding: 12)
                }
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .standard).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .watchTasks, size: .standard).frame(width: 234).panel(padding: 12)
                }
                WidgetBody(item: item, style: .standard, size: .wide).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(surface), .zero)
        }
        if name == "watchTall" {
            let body = WidgetBody(item: BoardItem(.watchlist), style: .standard, size: .tall)
                .frame(width: 234).panel(padding: 12).padding(12)
            return (AnyView(body), .zero)
        }
        guard let entry = first?.entry else { return nil }
        if name == "watchLink" { return (AnyView(WatchLinkSheet(entry: entry)), .zero) }
        if name == "watchRemove" { return (AnyView(WatchRemoveSheet(entry: entry)), .zero) }
        guard let session = try? WatchService(database: model.db).open(entry) else { return nil }
        switch name {
        case "watchTask": return (AnyView(WatchTaskSheet(session: session, index: 0)), .zero)
        case "watchJump": return (AnyView(WatchJumpSheet(session: session, selected: 0)), .zero)
        case "watchCopy": return (AnyView(WatchInspectSheet(session: session, earlier: false)), .zero)
        default: return nil
        }
    }
}
#endif
