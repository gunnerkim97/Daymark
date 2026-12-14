#if DEBUG
import SwiftUI
import DaymarkCore

@MainActor
enum ConnectionReportFixture {
    struct Fixture {
        let profile: AgentProfile
        let completed: UUID
        let failure: UUID
        let task: WorkItem
    }

    static func add(to model: Workspace, long: Bool = false) throws -> Fixture {
        guard model.isPreview else { throw DaymarkError("Connection examples need an isolated preview workspace.") }
        let profile = AgentProfile(name: long ? "서울 스튜디오에서 사용 중인 사진 에세이 편집용 긴 연결 이름" : "Studio desk",
                                   provider: .geminiCLI, model: "gemini-4-neon")
        let local = AgentProfile(name: "On this Mac", provider: .omlx,
                                 model: long ? "studio/very-long-model-name-that-needs-room-to-breathe-2026-q4" : "studio-writer")
        let cloud = AgentProfile(name: "Project planning", provider: .openAI, model: "planning-model")
        let task = WorkItem(title: "Prepare the ferry photo essay")
        let instant = model.now
        var latest: UUID?
        var failure: UUID?
        try model.db.transaction {
            try model.db.save(task)
            try model.db.save(profile)
            try model.db.save(local)
            func add(_ connection: AgentProfile, _ age: Int, _ title: String, _ seconds: Int, _ tokens: Int?,
                     _ status: AgentStatus = .completed, role: AgentRole = .writer, label: String? = nil) throws -> UUID {
                let prompt = "Review the selected material."
                var run = AgentRun(title: title, agent: connection.name, provider: connection.provider,
                                   model: label ?? connection.model,
                                   request: .init(prompt: prompt, profileID: connection.id, role: role,
                                                  taskID: role == .writer ? task.id : nil))
                run.status = status
                run.createdAt = instant.addingTimeInterval(-Double(age * 60))
                run.startedAt = run.createdAt.addingTimeInterval(2)
                run.updatedAt = run.createdAt.addingTimeInterval(Double(seconds + 2))
                run.finishedAt = status.isTerminal ? run.updatedAt : nil
                run.usage = AgentUsage(inputTokens: tokens.map { $0 + 740 }, outputTokens: tokens)
                if status == .failed { run.summary = "The connection closed before the answer arrived." }
                else if status == .completed {
                    run.summary = "The riverbank photo sets the scene."
                    run.output = "The riverbank photo sets the scene.\n\nOpen with the wide view, then move to the ferry crossing."
                } else { run.summary = status.label }
                try model.db.save(run)
                return run.id
            }
            latest = try add(profile, 4, long ? "사진 에세이의 첫 장면과 마지막 문장을 점검한 뒤 전체 제목 고르기" : "Write the opening paragraph", 12, 336)
            failure = try add(profile, 18, "Prepare a shorter caption", 5, nil, .failed, role: .reviewer)
            _ = try add(profile, 42, "Draft a caption for the ferry", 8, 211)
            _ = try add(profile, 77, "Trim the closing paragraph", 6, 167, label: "gemini-4-carbon")
            _ = try add(profile, 86, "Review the image sequence", 25, 1254, role: .reviewer)
            _ = try add(profile, 121, "Rework the title page", 8, 280, label: "gemini-4-carbon")
            _ = try add(profile, 133, "Summarize field notes", 21, nil, role: .researcher)
            _ = try add(local, 8, "Refine the cover copy", 24, 664)
            _ = try add(local, 90, "Proof the captions", 16, 632, role: .reviewer)
            _ = try add(local, 211, "Double-check dates", 14, 385)
            _ = try add(local, 233, "Outline the show", 3, nil, .cancelled, role: .planner)
            _ = try add(cloud, 746, "Prepare the launch week", 9, nil, role: .planner)
        }
        model.reload()
        guard let latest, let failure else { throw DaymarkError("Missing fixture runs.") }
        return Fixture(profile: profile, completed: latest, failure: failure, task: task)
    }

    static func pane(_ name: String, model: Workspace, size: NSSize) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        do {
            let dir = model.db.url.deletingLastPathComponent()
            let local = Workspace(database: try Database(url: dir.appendingPathComponent("\(UUID()).sqlite")))
            let env = ProcessInfo.processInfo.environment
            let fixture = env["DAYMARK_EMPTY"] == "1" ? nil : try add(to: local, long: env["DAYMARK_LONG"] == "1")
            let scope = name == "connectionDetails" ? fixture.map { ConnectionSelection($0.profile.id) } : nil
            let view = ConnectionHistoryPage(initial: scope, close: {}).environmentObject(local).padding(18)
            return (AnyView(view), size)
        } catch { return nil }
    }
}
#endif
