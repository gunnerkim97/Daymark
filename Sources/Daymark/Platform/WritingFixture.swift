#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor
enum WritingFixture {
    @discardableResult
    static func install(_ model: Workspace, long: Bool = false, proposal: Bool = true) throws -> Manuscript {
        guard model.isPreview else { throw DaymarkError("Writing fixtures require a temporary preview workspace.") }
        let tail = long ? " — " + String(repeating: "겨울 항구에서 들은 이야기와 기록 ", count: 4) : ""
        var log = Note(title: "Harbor log" + tail, body: """
        Wind light at dawn. Two crews waited beside the gate.
        The first ferry left at six, just before the bells.
        We counted eleven bicycles on the morning crossing.
        """)
        log.sourceURL = "https://example.org/harbor"
        let voice = Note(title: "Oral history" + tail, body: """
        Even in winter, the market opened early.
        You could hear the kettles before you could see the boats.
        My mother always gave the first cup to the ferryman.
        """)
        let guide = Note(title: "Survey notebook", body: "The new quay opened in the spring of 1982.")
        for note in [log, voice, guide] { try model.db.save(note) }
        var question = ResearchQuestion(title: "What did the morning crossing sound like?")
        question.sourceIDs = [voice.id]
        let highlight = try ResearchHighlight(source: voice, range: (voice.body as NSString).range(of:
            "You could hear the kettles before you could see the boats."))
        question.highlights = [highlight]
        try model.db.save(question)
        let quote = ManuscriptSource(passage: try RehearsalPassage(highlight, in: voice))
        let citation = ManuscriptSource(passage: try RehearsalPassage(log, range: (log.body as NSString).range(of:
            "The first ferry left at six, just before the bells.")))
        let unused = ManuscriptSource(passage: try RehearsalPassage(guide, range: NSRange(guide.body.startIndex..., in: guide.body)))
        let chapter = ManuscriptSection(title: "Before the bells" + tail, body: """
        The record gives us a departure time of six. \(citation.citation)

        For the people who worked on the quay, the morning began a little earlier. One woman remembered it by sound. \(quote.quotation)
        """)
        var draft = ManuscriptDraft(title: "The first crossing" + tail, target: 450, sections: [
            ManuscriptSection(title: "A winter harbor" + tail,
                              body: "At the water’s edge a dozen windows shone. The town was still asleep, except for a man rolling up a striped awning.",
                              finished: true),
            chapter,
            ManuscriptSection(title: "Across the water" + tail,
                              body: "The crossing took eleven minutes. On the way out, a rush of cold air slipped through the cabin."),
            ManuscriptSection(title: "The old quay" + tail),
            ManuscriptSection(title: "A cup of tea" + tail, body: "At the end of the pier she poured one more cup.")
        ], sources: [quote, citation, unused])
        let service = WritingService(database: model.db)
        let initial = try service.save(draft)
        try service.checkpoint(initial, label: "First draft")
        try draft.change(chapter.id) {
            $0.body = $0.body.replacingOccurrences(of: "The record gives us a departure time of six.",
                                                  with: "The harbor log puts the first crossing at six.")
            $0.body += "\n\nEvery day, a woman set a kettle on the little stove by the ticket window. The steam rose against the glass."
        }
        let version = try service.save(draft, replacing: initial)
        try service.checkpoint(version, label: "After the interviews")
        try draft.change(chapter.id) {
            $0.body = $0.body.replacingOccurrences(of: "Every day, a woman set a kettle",
                                                  with: "Each morning, her mother set a dented copper kettle")
            $0.body += "\n\nThe first cup was always for the ferryman."
        }
        let saved = try service.save(draft, replacing: version)
        if proposal {
            let request = try service.invite(saved, sectionID: chapter.id)
            let text = draft.section(chapter.id)?.body.replacingOccurrences(of: "The harbor log puts the first crossing at six.",
                with: "According to the harbor log, the first ferry cast off at six.")
                .replacingOccurrences(of: "The first cup was always for the ferryman.", with: "She always poured the first cup for the ferryman.") ?? ""
            try service.propose(text, token: request.token)
        }
        model.reload()
        return saved
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        switch name {
        case "writingWidget", "writingMini", "writingWide":
            let width: CGFloat = name == "writingWide" ? 621 : name == "writingMini" ? 256 : 314
            return (AnyView(WidgetCard(module: BoardItem(.writing))), NSSize(width: width, height: 270))
        case "writingPin":
            return (AnyView(WritingSourcePicker(room: model.writingRoom, replacing: nil)), .zero)
        case "writingNew":
            return (AnyView(WritingDetails(room: model.writingRoom, form: .new)), .zero)
        default: return nil
        }
    }
}
#endif
