#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor enum CanvasFixture {
    @discardableResult
    static func install(_ model: Workspace, long: Bool = false) throws -> CanvasBoard {
        guard model.isPreview else { throw DaymarkError("Canvas examples need an isolated workspace.") }
        let db = model.db
        let longName = "다음 주 녹음 인터뷰 확인 및 스튜디오 사진 인쇄용 최종 표지 검토와 인터뷰 승인"
        let project = Project(name: long ? longName : "Riverside photo essay")
        var note = Note(title: long ? longName : "A walk on the north bank", body: "Follow the ferry to the last bend.")
        note.tags = ["fieldwork"]
        var question = ResearchQuestion(title: long ? longName : "How did the ferry crossing change?")
        question.sourceIDs = [note.id]
        question.reviewedIDs = [note.id]
        var first = WorkItem(title: long ? longName : "Choose the opening photograph")
        first.day = model.now
        first.duration = 45
        first.progress = .doing
        first.projectID = project.id
        var last = WorkItem(title: long ? longName : "Send a proof to Mina")
        last.day = Planner().addingDays(1, to: model.now)
        last.duration = 15
        last.projectID = project.id
        try db.save(project)
        try db.save(note)
        try db.save(question)
        try db.storeTask(first)
        try db.storeTask(last)
        let a = CanvasBoard.Card(reference: .init(.project, project.id), at: .origin)
        let b = CanvasBoard.Card(reference: .init(.note, note.id), at: .init(-336, -112))
        let c = CanvasBoard.Card(reference: .init(.question, question.id), at: .init(-336, 112))
        let d = CanvasBoard.Card(sticky: long ? longName : "Eight photos. Follow the light from dawn to dusk.", ink: .honey, at: .init(0, -192))
        let e = CanvasBoard.Card(reference: .init(.task, first.id), at: .init(336, -112))
        let f = CanvasBoard.Card(sticky: long ? longName : "Try the wide shot before the portrait.", ink: .mint, at: .init(336, 112))
        let g = CanvasBoard.Card(reference: .init(.task, last.id), at: .init(0, 192))
        var board = CanvasBoard(title: long ? longName : "Field journal",
                                cards: [a,b,c,d,e,f,g],
                                arrows: [
                                    .init(from: b.id, to: a.id, label: "Setting"),
                                    .init(from: c.id, to: a.id, label: "Context"),
                                    .init(from: d.id, to: a.id, label: "Direction"),
                                    .init(from: a.id, to: e.id, label: "First"),
                                    .init(from: e.id, to: f.id, label: "Try"),
                                    .init(from: a.id, to: g.id, label: "Review")
                                ])
        try board.remember("First arrangement")
        var copy = board
        copy.remove(f.id)
        try copy.remember("Before the edit")
        copy.cards = board.cards
        copy.arrows = board.arrows
        try copy.remember("Ready to share")
        let service = CanvasService(database: db)
        _ = try service.save(CanvasBoard(title: "Printing options"), replacing: nil)
        let saved = try service.save(copy, replacing: nil)
        model.reload()
        return saved
    }

    static func pane(_ name: String, model: Workspace, size: CGSize) -> (AnyView, CGSize)? {
        if name == "canvasWidget" || name == "canvasWide" {
            return (AnyView(WidgetCard(module: BoardItem(.canvas))), .init(width: name == "canvasWide" ? 556 : 270, height: 270))
        }
        if name == "canvasNew" {
            return (AnyView(CanvasSheet(request: .init(.create(true))) { _, _ in }), .zero)
        }
        guard let board = model.preferredCanvas(model.items(CanvasBoard.self)) else { return nil }
        let target: CanvasRequest.Target
        switch name {
        case "canvasImport": target = .importJSON
        case "canvasExport": target = .exportJSON
        case "canvasReview":
            guard let data = try? CanvasInterchange.snapshot(board),
                  let review = try? CanvasInterchange.review(data, named: "Field notes") else { return nil }
            return (AnyView(CanvasImportSheet(review: review) { _, _, _ in }
                .padding(20).frame(width: 492).background(.canvas).foregroundStyle(.ink).tint(.brand)), .zero)
        case "canvasVersions": target = .versions
        case "canvasPicker": target = .picker(.origin)
        case "canvasArrow":
            guard let arrow = board.arrows.first else { return nil }
            target = .arrow(arrow)
        case "canvasSticky": target = .sticky(board.cards.first { $0.reference == nil }, .origin)
        case "canvasMove":
            guard let card = board.cards.first else { return nil }
            target = .move(card)
        case "canvasList", "canvasLinks":
            model.go(.canvas, id: board.id, section: name == "canvasLinks" ? .canvasArrows : .canvasItems)
            return (AnyView(CanvasPage()), size)
        default: return nil
        }
        return (AnyView(CanvasSheet(request: .init(target, board)) { _, _ in }), .zero)
    }
}
#endif
