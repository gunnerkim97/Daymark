#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

actor FixtureReminderReader: ReminderReading {
    private let choices: [ReminderListChoice]
    private var content: [String: [ReminderCandidate]]
    private var denied = false
    private var delay = false
    private(set) var listRequests = 0
    private(set) var opened = [String]()

    init(choices: [ReminderListChoice], content: [String: [ReminderCandidate]]) {
        self.choices = choices
        self.content = content
    }
    func deny() { denied = true }
    func delayNextRead() { delay = true }
    func replace(list: String, with records: [ReminderCandidate]) { content[list] = records }

    func lists() async throws -> [ReminderListChoice] {
        listRequests += 1
        if denied { throw ReminderReadFailure.permission }
        return choices
    }

    func pending(in list: ReminderListChoice) async throws -> [ReminderCandidate] {
        opened.append(list.id)
        if delay {
            delay = false
            try await Task.sleep(for: .seconds(5))
        }
        if denied { throw ReminderReadFailure.permission }
        guard let values = content[list.id] else { throw ReminderReadFailure.source }
        return values
    }
}

@MainActor
enum ReminderFixture {
    static func records(long: Bool = false) throws -> [ReminderCandidate] {
        let title = long ? "인터뷰의 마지막 세 문단을 확인하고 새 사진, 축약 설명과 함께 편집팀에 보내고 다음 교정 일정을 확정하기" : "Send the revised interview"
        return [
            try ReminderCandidate(identifier: "interview", title: title,
                                  due: DateComponents(year: 2026, month: 12, day: 15, hour: 12, minute: 30), priority: 1),
            try ReminderCandidate(identifier: "photo", title: "Choose the opening photograph",
                                  due: DateComponents(year: 2026, month: 12, day: 16), priority: 5),
            try ReminderCandidate(identifier: "notes", title: "Archive release forms",
                                  due: DateComponents(year: 2026, month: 12, day: 18), repeats: true),
            try ReminderCandidate(identifier: "check", title: "Check print quantities"),
            try ReminderCandidate(identifier: "folders", title: "Organize the studio folders", priority: 9),
            try ReminderCandidate(identifier: "past", title: "Reserve a table for the launch")
        ]
    }

    static func lists(long: Bool = false) -> [ReminderListChoice] {
        [
            ReminderListChoice(id: "issue", name: long ? "올해 마지막 호의 인터뷰와 사진 선정을 위한 편집 일정 전체 목록" : "Winter issue",
                               account: long ? "스튜디오의 공동 작업용 계정과 사진 편집 계정" : "iCloud"),
            ReminderListChoice(id: "studio", name: "Studio", account: "iCloud"),
            ReminderListChoice(id: "desk", name: "Studio", account: "On My Mac")
        ]
    }

    static func pane(_ name: String, model: Workspace, size: NSSize) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        do {
            let env = ProcessInfo.processInfo.environment
            let long = env["DAYMARK_LONG"] == "1", empty = env["DAYMARK_EMPTY"] == "1"
            let folder = model.db.url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            let db = try Database(url: folder.appendingPathComponent("reminders.sqlite"))
            let local = Workspace(database: db)
            let source = lists(long: long)
            let pending = empty ? [] : try records(long: long)
            let reader = FixtureReminderReader(choices: source, content: [source[0].id: pending])
            let project = Project(name: long ? "서울과 도쿄의 작업실에서 사진과 편집 자료를 수집하는 장기 프로젝트" : "Field journal")
            try db.save(project)
            let service = ReminderImport(database: db)
            if let copy = pending.last {
                try service.apply(service.preview([copy]), selected: [copy.id], current: [copy], timing: .omit, project: nil)
                try db.storeTask(WorkItem(title: "Check print quantities"))
            }
            let stage: ReminderFlow.Stage
            let selected = Set(pending.prefix(2).map(\.id))
            switch name {
            case "reminderMatch" where !pending.isEmpty:
                var prior = WorkItem(title: "Check print quantities")
                prior.day = TaskCapture.date("2026-12-14")
                prior.minute = 555
                prior.projectID = project.id
                try db.storeTask(prior)
                local.reload()
                let match = try service.preview(pending).rows.first(where: { $0.match == .sameTitle })
                if let match { return (AnyView(ReminderMatches(row: match).environmentObject(local)), .zero) }
                return nil
            case "reminderAccess", "reminderDenied": stage = .welcome
            case "reminderLists": stage = .lists(empty ? [] : source)
            case "reminderReceipt" where !pending.isEmpty:
                let receipt = try service.apply(service.preview(pending), selected: selected, current: pending,
                                                timing: .deadline, project: project)
                stage = .receipt(receipt)
            default:
                stage = .review(source[0], try service.preview(pending))
            }
            local.reload()
            let flow = ReminderFlow(projectID: project.id, reader: reader, stage: stage, selected: selected)
            if name == "reminderPlanned" { flow.timing = .planned }
            let sheet = ReminderCopySheet(flow: flow, parent: size).environmentObject(local).task {
                if name == "reminderDenied" {
                    await reader.deny()
                    flow.chooseList(local)
                }
            }
            return (AnyView(sheet), .zero)
        } catch { return nil }
    }
}
#endif
