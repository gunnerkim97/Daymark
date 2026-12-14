#if DEBUG
import SwiftUI
import DaymarkCore

/// Isolated example conversation. No network or real account activity.
@MainActor
enum AgentThreadFixture {
    static func runs(_ model: Workspace, long: Bool = false) -> [AgentRun] {
        let profiles = model.items(AgentProfile.self)
        let profilesByName = Dictionary(grouping: profiles, by: \.provider)
        let item = model.tasks.first { !$0.steps.isEmpty }
        let notes = model.items(Note.self)
        let base = Calendar.current.startOfDay(for: model.now).addingTimeInterval(32_400)
        var list = [AgentRun]()
        func add(_ title: String, name: String, provider: AgentProvider, role: AgentRole,
                 status: AgentStatus, text: String, parent: Int? = nil, output: String = "") {
            let profile = profilesByName[provider]?.first ?? AgentProfile(provider: provider)
            let request = AgentRequest(prompt: title, profileID: profile.id, role: role, taskID: item?.id,
                                       noteIDs: Array(notes.prefix(2).map(\.id)), parentRunID: parent.map { list[$0].id })
            var run = AgentRun(title: title, agent: name, provider: provider, model: profile.model, request: request)
            run.createdAt = base.addingTimeInterval(Double(list.count * 355))
            run.updatedAt = run.createdAt.addingTimeInterval(35)
            run.startedAt = run.createdAt
            run.status = status
            run.summary = text
            run.destination = profile.destination
            if status == .completed {
                run.finishedAt = run.updatedAt
                run.output = text + output
            }
            list.append(run)
        }
        let longName = "서울 스튜디오 출판계획 검토 전담 디렉터"
        let longPrompt = "다음 주 녹음 인터뷰 확인 및 스튜디오 사진 인쇄용 최종 표지 점검과 인터뷰 승인"
        add("How should we open the photo essay?", name: "Writing desk", provider: .omlx, role: .writer,
            status: .completed, text: "Lead with the ferry before the first crossing.")
        add("Which two photos work best together?", name: "Gemini CLI", provider: .geminiCLI, role: .researcher,
            status: .completed, text: "Pair the waiting room with the river at dawn.", parent: 0)
        add(long ? (Array(repeating: longPrompt, count: 4).joined(separator: " ")) : "What should I check before we send these two pages to print?",
            name: long ? longName : "Gemini CLI",
            provider: .geminiCLI, role: .reviewer, status: .completed,
            text: "Keep the horizon above the fold and check the interview credit.", parent: 1,
            output: """


            ## Proof checklist
            1. Print **both pages** on the same paper stock.
            2. Fold the proof to check the ferry’s position.
            3. Confirm the speaker’s name against the recording.

            > Leave enough space for a two-line caption.
            """)
        add("Check the interview credit", name: "Writing desk", provider: .omlx, role: .reviewer,
            status: .blocked, text: "Which name did the ferry operator approve for publication?", parent: 2)
        add("Try a quieter opening", name: "Studio", provider: .codex, role: .writer, status: .completed,
            text: "Use the empty ferry terminal as the first image.", parent: 0)
        add("Draft a caption for the terminal", name: "Writing desk", provider: .omlx, role: .writer,
            status: .running, text: "Checking the departure time in the field notes.", parent: 4)
        return list
    }
}
#endif
