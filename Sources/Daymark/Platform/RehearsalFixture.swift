#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor
enum RehearsalFixture {
    static func install(_ model: Workspace, long: Bool) throws {
        guard model.isPreview, model.items(RehearsalCard.self).isEmpty else { return }
        let service = RehearsalService(database: model.db)
        let notes = model.items(Note.self)
        guard let walk = notes.first(where: { $0.title == "North bank walk" }),
              let paper = notes.first(where: { $0.title == "Paper and binding" }),
              let interview = notes.first(where: { $0.title == "Interview highlights" }) else { return }
        let deck = long ? "한강 사진 에세이 취재와 촬영 인터뷰를 포함한 아주 긴 카드 모음" : "Field journal"
        func day(_ value: Int) -> Date { Planner().addingDays(value, to: model.now) }
        func passage(_ note: Note) throws -> RehearsalPassage {
            try RehearsalPassage(note, range: NSRange(note.body.startIndex..<note.body.endIndex, in: note.body))
        }
        let source = try passage(walk)
        try service.save(RehearsalPrompt(deck: deck, passage: source, blank: (source.quote as NSString).range(of: "35 mm lens")), now: day(-2))
        let ferry = try passage(interview)
        try service.save(RehearsalPrompt(deck: deck,
            question: long ? String(repeating: "첫 배가 출발하고 마지막 배가 도착하는 풍경을 취재한 사진 에세이의 첫 장과 마지막 장을 연결하는 주제는 무엇일까요? ", count: 4)
                           : "What connects the opening and closing shots?",
            answer: "The ferry crossing.", passage: ferry), now: day(-1))
        let cards = [
            ("What does 역광 mean?", "Backlight", "한국어"),
            ("Where do we measure exposure for a silhouette?", "The bright background.", "Camera notes"),
            ("What belongs on a contact sheet?", "Frame number, roll and date.", "Camera notes")
        ]
        for (index, entry) in cards.enumerated() {
            try service.save(RehearsalPrompt(deck: entry.2, question: entry.0, answer: entry.1),
                             now: day(0).addingTimeInterval(Double(index + 10)))
        }
        let missing = Note(title: "Early print brief", body: "The first proof should go to the editor.")
        try model.db.save(missing)
        try service.save(RehearsalPrompt(deck: deck, question: "Who gets the first proof?",
                                         answer: "The editor", passage: passage(missing)), now: day(0).addingTimeInterval(17))
        try model.db.delete(Note.self, id: missing.id)
        let support = try passage(paper)
        try service.propose(RehearsalPrompt(deck: deck, passage: support,
                                           blank: (support.quote as NSString).range(of: "warm uncoated stock")),
                            now: day(0).addingTimeInterval(19))
        let later = [
            ("사진 인화", "Print photographs", 1), ("노출", "Exposure", 1),
            ("줌 렌즈", "Zoom lens", 3), ("필름 현상", "Develop film", 4), ("역광 촬영", "Backlit photography", 4),
            ("렌즈 조리개", "Lens aperture", 4), ("초점 거리", "Focal length", 6), ("구도", "Composition", 7)
        ]
        for (number, entry) in later.enumerated() {
            let (question, answer, offset) = entry
            let start = day(offset - 12)
            guard let card = try service.save(RehearsalPrompt(deck: "한국어", question: question, answer: answer), now: start).after else { continue }
            var current = card
            for date in [start, day(offset - 7)] {
                let at = date.addingTimeInterval(Double(8 * 3600 + 120 * number))
                let index = RehearsalIndex(cards: [current], notes: [], now: at)
                var session = RehearsalSession(index.rows)
                guard let turn = session.current else { break }
                let plan = current.plan(current.reviews.isEmpty ? .easy : .good, now: at)
                try session.rate(plan, turn: turn, using: service, now: at)
                if let saved = try model.db.get(RehearsalCard.self, id: card.id) { current = saved }
            }
        }
        model.reload()
    }

    static func index(_ model: Workspace) -> RehearsalIndex {
        RehearsalIndex(cards: model.items(RehearsalCard.self), notes: model.items(Note.self), now: model.now)
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        switch name {
        case "rehearsalCard", "rehearsalMini", "rehearsalWide":
            let width: CGFloat = name == "rehearsalMini" ? 270 : name == "rehearsalWide" ? 602 : 308
            return (AnyView(WidgetCard(module: BoardItem(.rehearsal))), NSSize(width: width, height: 270))
        case "rehearsalNew": return (AnyView(RehearsalEditor(RehearsalDraft())), .zero)
        case "rehearsalEditor", "rehearsalRepair", "rehearsalProposal":
            let scope: RehearsalIndex.Scope = name == "rehearsalRepair" ? .checkSource :
                name == "rehearsalEditor" ? .due : .proposals
            guard let card = index(model).cards(scope).first?.card else { return nil }
            return (AnyView(RehearsalEditor(RehearsalDraft(original: card))), .zero)
        case "rehearsalSource":
            guard let passage = index(model).cards(.due).first?.card.prompt.passage else { return nil }
            return (AnyView(RehearsalSourceReader(passage: passage)), .zero)
        default: return nil
        }
    }
}
#endif
