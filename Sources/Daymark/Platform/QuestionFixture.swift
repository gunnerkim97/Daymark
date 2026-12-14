#if DEBUG
import DaymarkCore
import SwiftUI

@MainActor
enum QuestionFixture {
    @discardableResult
    static func install(_ model: Workspace, long: Bool = false) throws -> WorkerChoice {
        guard model.isPreview else { throw DaymarkError("Questions fixtures are for previews only.") }
        let task = model.tasks.first(where: { $0.projectID != nil })
        let shared = try QuestionLesson.install(in: model.db, projectID: task?.projectID, taskID: task?.id)
        let service = QuestionService(database: model.db)
        let agents = AgentService(database: model.db)
        for (i, name) in ["Caption editor", "Photo archivist", "Production", "Research"].enumerated() {
            let titles = ["Confirm the order of the final captions", "Check reproduction rights", "Reserve press time", "Review recordings"]
            let prompt = ["Should the last photograph carry its original Korean caption?", "Who owns the ferry photograph?",
                          "Which day should we reserve the press?", "Which interview should I check first?"]
            let run = try agents.beginExternal(title: titles[i], agent: long ? name + " for the winter issue of the journal" : name,
                                               taskID: task?.id, acceptsQuestions: true)
            let post = try service.ask(runID: run.id, sequence: 1, message: prompt[i] + (long ? String(repeating: " 항구 기록 사진을 확인해 주세요.", count: 4) : ""))
            if i == 0 { continue }
            if i == 3 { try agents.cancel(run.id); continue }
            let response = try QuestionReview(selected: [post], answer: i == 1 ? nil : "Friday morning")
            _ = try service.send(response)
            if i == 2 { _ = try service.poll(id: post.id, runID: run.id, receive: true) }
        }
        model.reload()
        return shared
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        switch name {
        case "questionWidget", "questionMini", "questionWide":
            let width: CGFloat = name == "questionWide" ? 621 : name == "questionMini" ? 256 : 314
            return (AnyView(WidgetCard(module: BoardItem(.questions))), NSSize(width: width, height: 270))
        case "questionReply", "questionDirect":
            guard let group = model.questionIndex.waiting.first(where: {
                name == "questionReply" ? $0.posts.count == 3 : $0.first.choice == nil
            }) else { return nil }
            return (AnyView(QuestionReply(group)), .zero)
        case "questionEdit":
            let choice = model.items(WorkerChoice.self).first { $0.title.hasPrefix("Finished") }
            return (AnyView(QuestionChoiceEditor(ChoiceDraft(existing: choice))), .zero)
        case "questionLesson": return (AnyView(QuestionGuide()), .zero)
        default: return nil
        }
    }
}
#endif
