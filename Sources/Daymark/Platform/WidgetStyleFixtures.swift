#if DEBUG
import SwiftUI
import DaymarkCore

extension RenderFixtures {
    static func widgetStyles(_ model: Workspace) throws {
        guard model.isPreview else { throw DaymarkError("Widget examples need a preview database.") }
        var prefs = model.prefs
        let first: [ModuleID] = [.tasks, .planner, .agents, .library, .routines, .review]
        for item in first.map({ BoardItem($0) }) {
            if let alternative = item.styles.last { prefs.setStyle(alternative, for: item) }
        }
        switch ProcessInfo.processInfo.environment["DAYMARK_STYLE_WIDTH"] {
        case "compact": prefs.wideWidgets = []
        case "wide": prefs.wideWidgets = Set(first)
        default: break
        }
        prefs.order = first + prefs.order.filter { !first.contains($0) }
        model.prefs = prefs
        let tasks = model.tasks.filter { !$0.isDone }.sorted(by: WorkItem.plannedOrder)
        guard !tasks.isEmpty else { return }
        for (index, task) in tasks.prefix(5).enumerated() {
            var copy = task
            copy.progress = index < 4 ? .doing : .hold
            try model.db.storeTask(copy)
        }
        if let anchor = tasks.first(where: { $0.minute != nil }) {
            var task = WorkItem(title: "Pick up the test prints")
            task.day = anchor.day
            task.minute = anchor.minute
            task.duration = 15
            try model.db.storeTask(task)
        }
        if ProcessInfo.processInfo.environment["DAYMARK_LONG"] == "1",
           var example = model.items(AgentRun.self).first(where: { $0.usage.totalTokens != nil }) {
            example.model = "사용자 지정 업무 모델 및 장문 테스트 / Local editing with a long model name"
            example.usage = AgentUsage(inputTokens: 1_010_123_456, outputTokens: 100_000_000)
            try model.db.save(example)
        }
        model.reload()
        try timeEstimates(model)
        if model.decisions.entries.isEmpty { _ = try decisionHistory(model) }
        if try ReadingQueue(database: model.db).items.isEmpty { try ReadingQueueDemo.install(model) }
    }

    static func stylePane(_ name: String, model: Workspace, size: NSSize) -> (AnyView, NSSize)? {
        guard model.isPreview else { return nil }
        if name == "styleUsage" {
            let runs = model.items(AgentRun.self)
            let snapshot = ModelUsageSnapshot(runs: runs, start: Planner().addingDays(-6, to: model.now), calendar: .current)
            model.go(.agents, section: .agentUsageModel(snapshot.buckets.last?.id))
            return (AnyView(AgentUsagePage(runs: runs).padding(22).background(.canvas)), size)
        }
        let module: ModuleID = switch name {
        case "styleTasks": .tasks
        case "stylePlanner": .planner
        case "styleLibrary": .library
        case "styleRoutines": .routines
        case "styleReview": .review
        default: .agents
        }
        return (AnyView(WidgetStyleEditor(BoardItem(module), in: model.prefs)), .zero)
    }
}
#endif
