#if DEBUG
import SwiftUI
import AppKit
import DaymarkCore

@MainActor
enum HandoffFixture {
    struct Sample {
        let task: WorkItem
        let mark: TaskHandoff
        let note: Note
        let question: ResearchQuestion
        let run: AgentRun
    }

    static func install(_ model: Workspace, long: Bool = false, missing: Bool = false) throws -> Sample {
        guard model.isPreview else { throw DaymarkError("Use a temporary workspace for bookmarks.") }
        let db = model.db
        let now = model.now
        let date = Calendar.current.startOfDay(for: now)
        var task = WorkItem(title: long ? "다음 주 화요일 편집자와 함께 검토할 원고의 사진 위치, 면별 구성과 최종 인쇄 전 필요한 확인 사항" : "Finish the riverside interview")
        let project = Project(name: long ? "지금 작업 중인 산책 기록과 사진집을 한 권으로 엮는 프로젝트" : "Photo essay")
        try db.save(project)
        task.projectID = project.id
        task.day = date
        task.minute = 580
        task.duration = 45
        task.steps = [Step(title: "Check the recording"), Step(title: long ? "인쇄 전 마지막으로 건널목 사진과 배편에 대한 인터뷰 녹취를 함께 확인" : "Confirm the ferry caption"), Step(title: "Send to the editor")]
        task.steps[0].isDone = true
        task.progress = .doing
        try db.storeTask(task)
        var note = Note(title: long ? "지난달 녹음한 인터뷰 중 배편과 해당 표지 사진에 대한 설명이 들어간 부분" : "Ferry operator transcript")
        note.taskID = task.id
        note.body = "The first boat leaves at six."
        note.updatedAt = now.addingTimeInterval(-4_200)
        try db.save(note)
        var question = ResearchQuestion(title: long ? "표지 앞면에 넣을 장면은 어느 쪽이 더 자연스러운 흐름을 만들어 주는가?" : "Which photo should lead the story?", taskID: task.id)
        question.updatedAt = now.addingTimeInterval(-3_600)
        try db.save(question)
        var run = AgentRun(title: long ? "배편을 소개하는 사진 설명을 확인하면서 원문에 등장하는 모든 날짜와 시간을 점검하기" : "Compare the two captions", agent: "Gemini CLI",
                           provider: .geminiCLI, model: "Neon", request: AgentRequest(prompt: "Review the date.", taskID: task.id))
        run.status = .running
        run.updatedAt = now.addingTimeInterval(-2_500)
        try db.save(run)
        let action = long ? String(repeating: "녹음에서 배 출항 시간과 돌아오는 시간을 다시 듣고 파란색 교정지 두 번째 장의 사진 설명에 빠진 날짜를 더합니다. ", count: 4)
            : "Replay the answer at 08:42. Check the date before sending the caption to Mina."
        let receipt = try HandoffService(database: db).save(task: task, replacing: nil, next: action,
            step: task.steps[1].id, targets: [.init(.note, note.id), .init(.question, question.id), .init(.run, run.id)],
            now: now.addingTimeInterval(-1_950))
        guard let mark = receipt.after else { throw DaymarkError("No sample bookmark.") }
        task.minute = 825
        try db.storeTask(task)
        run.status = .completed
        run.updatedAt = now.addingTimeInterval(-600)
        run.finishedAt = run.updatedAt
        run.output = "Check the first crossing in the recording."
        run.summary = "Compare the time against the interview."
        try db.save(run)
        var separate = Note(title: "Paper and binding")
        separate.updatedAt = now.addingTimeInterval(-300)
        try db.save(separate)
        if missing {
            try db.delete(WorkItem.self, id: task.id)
            try db.delete(Note.self, id: note.id)
            model.prefs.disabled.insert(.agents)
        }
        model.reload()
        return Sample(task: task, mark: mark, note: note, question: question, run: run)
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        do {
            let db = try Database(url: model.db.url.deletingLastPathComponent().appendingPathComponent("\(name)-\(UUID()).sqlite"))
            let local = Workspace(database: db)
            let long = ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1"
            let empty = name == "handoffEmpty" || ProcessInfo.processInfo.environment["DAYMARK_EMPTY"] == "1"
            let sample = empty ? nil : try install(local, long: long, missing: name == "handoffMissing")
            let view: AnyView
            if let sample, name == "handoffFocus" {
                local.go(.focus, id: sample.task.id)
                view = AnyView(FocusPage().frame(width: 895, height: 560).background(.canvas))
            } else if let sample, ["handoffEdit", "handoffPick"].contains(name) {
                let draft = HandoffDraft(task: sample.task, original: sample.mark)
                view = AnyView(HandoffEditor(draft: draft, choosing: name == "handoffPick") {}
                    .padding(20).frame(width: 562, height: 492).background(.canvas))
            } else if sample != nil, name == "handoffShelf" {
                for pair in [("Send the press proof", "Choose one stock from the swatches."), ("Review the map", "Check the north bank crossing with Mina.")] {
                    var task = WorkItem(title: pair.0)
                    var project = Project(name: long ? "다음 계절에 선보이는 강가 산책 기록과 도보 탐방 지도를 묶은 사진집" : (pair.0 == "Review the map" ? "Field notes" : "Print studio"))
                    project.tint = pair.0 == "Review the map" ? "teal" : "blue"
                    try db.save(project)
                    task.projectID = project.id
                    try db.storeTask(task)
                    try HandoffService(database: db).save(task: task, replacing: nil, next: pair.1)
                }
                local.reload()
                view = AnyView(HandoffSheet(taskID: nil))
            } else {
                view = AnyView(HandoffSheet(taskID: sample?.task.id))
            }
            return (AnyView(view.environmentObject(local)), .zero)
        } catch { return nil }
    }
}
#endif
