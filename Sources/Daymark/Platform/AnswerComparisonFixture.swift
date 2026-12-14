#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor
enum AnswerComparisonFixture {
    static func make(_ model: Workspace) throws -> (AnswerComparisonGroup, AgentProfile) {
        guard model.isPreview else { throw DaymarkError("Expected a preview workspace.") }
        let long = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
        let title = long ? "다음 주 사진집의 첫 페이지에 실릴 인터뷰와 스튜디오 사진 인쇄용 최종 표지 점검" : "Choose the opening spread"
        let batch = UUID()
        let profile = AgentProfile(name: "Studio editor", provider: .omlx, model: "local-editor")
        let sources: [(String, AgentProvider, String, AgentRole, String)] = [
            (long ? "동네 인터뷰를 준비하는 서울 스튜디오 원고 담당 디렉터" : "Picture editor", .geminiCLI, "gemini-4-neon", .reviewer,
             """
             Open on the empty terminal. The rows of seats lead the eye toward the river and leave room for the title.

             Place the ferry on the next spread, after the reader hears the operator’s voice. Check that the small timetable stays legible on the folded proof.
             """),
            ("Story desk", .geminiCLI, "gemini-4-carbon", .writer,
             """
             Put the ferry crossing first. Seeing the boat before the interview gives the reader a sense of distance and scale.

             Let the terminal photograph close the piece. By then the empty seats suggest the last trip of the day.
             """),
            ("Production", .omlx, "local-editor", .planner,
             "Print both versions at full size and fold each proof. Check the center seam and the space needed for a two-line caption.")
        ]
        var runs: [AgentRun] = []
        try model.db.transaction {
            try model.db.save(profile)
            for (index, source) in sources.enumerated() {
                var run = AgentRun(title: title, agent: source.1.label, provider: source.1, model: source.2,
                                   request: .init(prompt: title, role: source.3))
                run.status = .completed
                run.teamBatchID = batch
                run.teamMemberName = source.0
                run.output = source.4
                run.summary = String(source.4.prefix(while: { $0 != "\n" }))
                let finished = model.now.addingTimeInterval(-Double(index * 60))
                run.finishedAt = finished
                run.createdAt = finished.addingTimeInterval(-20)
                run.updatedAt = finished
                if index != 2 { run.usage = AgentUsage(inputTokens: 745 + index * 30, outputTokens: 168 + index * 23) }
                try model.db.save(run)
                if let saved = try model.db.get(AgentRun.self, id: run.id) { runs.append(saved) }
            }
        }
        model.reload()
        return (AnswerComparisonGroup(id: batch, title: title, runs: runs), profile)
    }

    static func pane(_ name: String, model: Workspace, size: NSSize) -> (AnyView, NSSize)? {
        do {
            let (group, profile) = try make(model)
            let first = group.runs[0]
            let count = first.output.prefix { $0 != "\n" }.count
            let report = try AnswerComparison.compare(group.runs, passages: [first.id: .init(first.id, count: count)])
            let preview = try AnswerComparison.preview(report, profile: profile.id, in: model.db)
            switch name {
            case "comparisonStatus":
                return (AnyView(WorkerStatusPage(runs: group.runs, taskID: .constant(nil)).padding(22)), size)
            case "comparisonTeam":
                return (AnyView(TeamPage().padding(22)), size)
            case "comparisonPassage":
                return (AnyView(AnswerPassageEditor(answer: report.answers[0]) { _ in }), .zero)
            case "comparisonOptions":
                return (AnyView(AnswerComparisonEditor(report: report, profile: profile.id)), .zero)
            case "comparisonReview":
                return (AnyView(AnswerComparisonEditor(report: report, profile: profile.id, reviewed: preview)), .zero)
            case "comparisonResult":
                var run = try AnswerComparison.prepare(preview, digest: preview.digest, in: model.db)
                run.status = .completed
                run.startedAt = run.createdAt
                run.finishedAt = run.createdAt.addingTimeInterval(8)
                run.output = "Choose which moment should introduce the operator.\nThe terminal offers space for a title [A]. The ferry establishes scale [B]. Fold a proof of each before deciding [C]."
                run.summary = "Choose which moment should introduce the operator."
                run.usage = AgentUsage(inputTokens: 312, outputTokens: 41)
                try model.db.save(run)
                try model.db.delete(AgentRun.self, id: first.id)
                model.reload()
                return (AnyView(AgentDetail(run: run, back: {}, retry: { _ in }).padding(22)), size)
            default:
                return (AnyView(AnswerComparisonPage(group: group, origin: "Team", back: {}, find: "ferry").padding(22)), size)
            }
        } catch { return nil }
    }
}
#endif
