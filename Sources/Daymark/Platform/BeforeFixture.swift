#if DEBUG
import AppKit
import SwiftUI
import DaymarkCore

@MainActor enum BeforeFixture {
    struct DataSet {
        let jacket: WorkItem
        let other: WorkItem
        let similar: WorkItem
        let anotherProject: WorkItem
        let local: UUID
        let linked: UUID
        let source: MemorySourceKey
    }

    static func install(_ model: Workspace, long: Bool) throws -> DataSet {
        guard model.isPreview, model.items(BeforeRule.self).isEmpty else { throw DaymarkError("Use an isolated empty example.") }
        let database = model.db
        let service = BeforeService(database: database)
        let gallery = Project(name: long ? "서울시립미술관 국제교류전 전시 도록 제작 및 현장 설치" : "Gallery")
        let studio = Project(name: gallery.name)
        try database.save(gallery)
        try database.save(studio)
        let now = Calendar.current.startOfDay(for: model.now)
        func add(_ title: String, _ offset: Int, _ minute: Int, _ tags: [String], _ id: UUID,
                 due: Int? = nil) throws -> WorkItem {
            var work = WorkItem(title: title)
            work.projectID = id
            work.day = Planner().addingDays(offset, to: now)
            work.deadline = due.map { Planner().addingDays($0, to: now) }
            work.minute = minute
            work.tags = tags
            try database.storeTask(work)
            guard let item = try database.get(WorkItem.self, id: work.id) else {
                throw DaymarkError("Missing synthetic task.")
            }
            return item
        }
        let tag = long ? "인쇄" : "print"
        let jacket = try add(long ? "국제교류전 전시 도록의 표지와 책등, 날개 안쪽의 최종 교정쇄를 검토하고 수정 의견 남기기" :
                                "Check the book jacket", 0, 540, [tag], gallery.id)
        let other = try add(long ? "인쇄소와 두 번째 교정 일정 확인하기" : "Confirm the paper stock", 0, 735, [tag], gallery.id)
        let third = try add("Bring the press proof", 2, 840, [tag], gallery.id, due: 5)
        let similar = try add("Test the printer", 0, 550, [tag + "er"], gallery.id)
        let outside = try add("Enlarge the poster", 0, 620, [tag], studio.id)
        let text = try add("Send final captions", 1, 830, ["copy"], gallery.id, due: 0)
        let hanging = try add("Check the hanging plan", 3, 780, ["install"], gallery.id)
        let older = try add("Approve the colour bars", -1, 887, ["copy"], gallery.id)

        @discardableResult func save(_ work: WorkItem, _ tag: String, _ action: BeforeMoment, _ words: String) throws -> UUID {
            let review = try service.preview(task: work, condition: .tag(tag), moment: action, instruction: .personal(words))
            try service.save(review)
            return review.topic.id
        }
        let local = try save(jacket, tag, .focus, long ?
            "인쇄소에 최종 승인을 보내기 전에 반드시 실제 종이로 접은 견본의 책등과 제목 위치를 다시 확인하세요." :
            "Check the spine on a folded sample.")
        try save(jacket, tag, .agent, "Keep the printer’s quote out of the request.")
        try save(text, "copy", .agent, "Remove the contributor’s personal address.")
        try save(hanging, "install", .focus,
                 "Measure the wall before moving the frames.")

        var policy = try MemoryPolicy.current(database)
        policy.enabled = true
        policy.providers = [.projects, .tasks, .statements]
        policy.embedding = .init(provider: .off)
        let memory = MemoryService(database: database)
        try memory.configure(policy)
        let source = try MemoryEntry(subject: "Our screen proof", predicate: "failed because",
            object: "the fold covered the date", category: .negative,
            details: "The fold covered the printed date on the inside flap.", projectID: gallery.id, method: .worker)
        try database.save(source)
        guard let fact = try memory.timeline(project: gallery.id, category: .negative).first else {
            throw DaymarkError("Missing check source.")
        }
        try memory.review(fact, as: .confirm)
        guard let passage = try service.choices(for: jacket).passages.first else {
            throw DaymarkError("Missing approval.")
        }
        let linked = try service.preview(task: jacket, condition: .task(jacket.id), moment: .focus,
                                         instruction: .memory(passage.reference))
        try service.save(linked)
        let choices: [(WorkItem, BeforeMoment, BeforeDecision)] = [
            (older, .agent, .checked), (other, .agent, .skipped), (third, .focus, .checked)
        ]
        for (work, event, choice) in choices {
            guard let row = try service.board(for: work.id, moment: event).pending.first?.pending.first else {
                throw DaymarkError("Missing task check.")
            }
            try service.choose(choice, for: row)
        }
        model.reload()
        return DataSet(jacket: jacket, other: other, similar: similar, anotherProject: outside,
                       local: local, linked: linked.topic.id, source: MemorySourceKey(source))
    }

    static func route(_ name: String, _ model: Workspace) {
        let single = model.items(BeforeRule.self).first { $0.fromMemory }
        var id: UUID?
        if case let .task(key) = single?.condition { id = key }
        switch name {
        case "beforeFocus": model.go(.focus, id: id)
        case "beforeWeek": model.go(.before, section: .beforeWeek)
        case "beforeReviewed": model.go(.before, section: .beforeReviewed)
        case "beforeTask": model.go(.before, id: id)
        case "beforeRule": model.go(.before, id: single?.id, section: .beforeRules)
        case "beforeRules": model.go(.before, section: .beforeRules)
        default: model.go(.before)
        }
    }

    static func pane(_ name: String, model: Workspace) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        if name == "beforeGuide" { return (AnyView(FieldGuide(initial: .before)), .zero) }
        if name == "beforeCards" {
            let item = BoardItem(.before)
            let views = VStack(spacing: 12) {
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .glance).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .beforeWeek, size: .glance).frame(width: 234).panel(padding: 12)
                }
                HStack(spacing: 12) {
                    WidgetBody(item: item, style: .standard, size: .standard).frame(width: 234).panel(padding: 12)
                    WidgetBody(item: item, style: .beforeWeek, size: .standard).frame(width: 234).panel(padding: 12)
                }
                WidgetBody(item: item, style: .standard, size: .wide).frame(width: 504).panel(padding: 12)
            }.padding(14)
            return (AnyView(views), .zero)
        }
        if name == "beforeChoose" { return (AnyView(BeforeEditor(task: nil)), .zero) }
        guard ["beforeEdit", "beforeSource", "beforeAgent", "beforeReader", "beforeLocal",
               "beforeTrial", "beforeNear", "beforeSameName", "beforeMatch", "beforeShared"].contains(name),
              let board = try? BeforeService(database: model.db).board(),
              let single = board.topics.first(where: \.rule.fromMemory),
              let task = single.matches.first?.task else { return nil }
        guard let local = board.topics.first(where: {
            $0.rule.matches(task) && !$0.rule.fromMemory && $0.rule.moment == .focus
        }) else { return nil }
        switch name {
        case "beforeTrial", "beforeNear", "beforeSameName", "beforeMatch":
            let initial: WorkItem?
            switch name {
            case "beforeNear": initial = model.tasks.first { $0.title == "Test the printer" }
            case "beforeSameName": initial = model.tasks.first { $0.title == "Enlarge the poster" }
            case "beforeMatch": initial = task
            default: initial = nil
            }
            let trial = PageScroll { BeforeInspector(topic: local, initial: initial).padding(16) }
            return (AnyView(trial.frame(width: 520, height: 465)), .zero)
        case "beforeShared": return (AnyView(BeforeConfirmation(topic: local, action: .tools)), .zero)
        case "beforeEdit":
            return (AnyView(BeforeEditor(task: task, topic: local)), .zero)
        case "beforeSource": return (AnyView(BeforeEditor(task: task, topic: single)), .zero)
        case "beforeLocal": return (AnyView(BeforeEditor(task: task)), .zero)
        case "beforeAgent":
            let draft = AgentRequest(prompt: "Check the proof before the next review.", taskID: task.id)
            return (AnyView(AgentComposer(draft: draft, offersBriefing: true)), .zero)
        case "beforeReader":
            guard let example = try? BeforeService(database: model.db).board(for: task.id, moment: .focus).job(task.id) else {
                return nil
            }
            return (AnyView(BeforeCueReader(taskID: example.id, moment: .focus)), .zero)
        default: return nil
        }
    }
}
#endif
