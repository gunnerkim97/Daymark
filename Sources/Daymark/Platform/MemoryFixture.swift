#if DEBUG
import DaymarkCore
import SwiftUI

@MainActor enum MemoryFixture {
    static func install(_ model: Workspace, long: Bool) async throws {
        guard model.isPreview else { throw DaymarkError("Memory fixtures need a preview.") }
        let db = model.db
        let service = MemoryService(database: db)
        var options = MemoryPolicy()
        options.enabled = true
        options.providers = [.projects, .tasks, .library, .statements, .documents, .decisions, .sessions, .diary, .goals]
        options.embedding = .init(provider: .off)
        try service.configure(options)
        let project = Project(name: "Harbor portraits")
        try db.save(project)
        let series = long ? String(repeating: "두 번째 인쇄소 방문과 늦가을 전시 준비 ", count: 6) : "Harbor portraits"
        let values: [(String, String, String, MemoryClass, String)] = [
            (series, "uses", "cotton paper", .decision, "Cotton keeps the grain in the darker portraits visible under the gallery lights."),
            (series, "has owner", "Mina", .semantic, "Mina will coordinate the edits and sign off on the final print list."),
            (series, "has owner", "Sora", .semantic, "Sora was listed as the owner in Monday’s call notes."),
            ("Night proofs", "failed because", "the ink was still wet", .negative, "A stack of damp proofs left transfer marks. Leave the next set out overnight."),
            ("Print review", "needs", "a fresh proof", .prospective, "Bring a second copy of the ferry portrait to Friday’s review."),
            ("Mina", "prefers", "warm white", .preference, "The warmer tone keeps the skin tones close to the original negative."),
            ("Framing", "starts with", "measuring the final print", .procedural, "Wait until the paper has dried before trimming.")
        ]
        for (index, row) in values.enumerated() {
            let author: MemoryOrigin = index == 4 ? .worker : .person
            let record = try MemoryEntry(subject: row.0, predicate: row.1, object: row.2, category: row.3,
                                         details: row.4, projectID: project.id, method: author,
                                         now: Date().addingTimeInterval(Double(-index * 7200)))
            try service.add(record)
        }
        for query in ["Harbor portraits", "Mina", "Print review"] {
            _ = try await service.retrieve(.init(query, project: project.id, budget: .compact, session: query == "Mina"))
        }
        if ProcessInfo.processInfo.environment["DAYMARK_PAGES"]?.split(separator: ",").contains("memoryChanges") == true {
            _ = try await changedReceipt(model, long: long)
        }
        model.reload()
        for _ in 0..<100 {
            if model.memoryShelf.overview != nil { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw DaymarkError(model.memoryShelf.message ?? "The Memory fixture did not finish.")
    }

    static func changedReceipt(_ model: Workspace, long: Bool) async throws -> MemoryReceiptCheck {
        guard model.isPreview else { throw DaymarkError("Use an isolated preview.") }
        let project = Project(name: "Fourth edition")
        try model.db.save(project)
        let service = MemoryService(database: model.db)
        let subject = long ? String(repeating: "바닷가 인물 사진전 도록 인쇄 ", count: 7) : "Exhibition catalogue"
        for (predicate, object) in [("uses", "linen"), ("has owner", "June"), ("starts with", "a foldout"),
                                    ("requires", "a foil stamp"), ("depends on", "a dry proof")] {
            try service.add(MemoryEntry(subject: subject, predicate: predicate, object: object, category: .decision,
                                        projectID: project.id))
        }
        let original = try await service.retrieve(.init(subject, project: project.id, budget: .extended, category: .decision, session: true))
        guard let material = original.facts.first(where: { $0.object.name == "linen" }),
              let finish = original.facts.first(where: { $0.object.name == "a foil stamp" }) else {
            throw DaymarkError("Expected the print decisions to appear in the test briefing.")
        }
        try service.correct(material, object: "cotton", details: "The printer confirmed stock for the new cover.")
        try service.review(finish, as: .reject)
        try service.add(MemoryEntry(subject: subject, predicate: "has owner", object: "Yuna",
                                    category: .decision, projectID: project.id))
        return try service.checkReceipt(original.receipt.id)
    }

    static func pane(_ name: String, model: Workspace, width: CGFloat, height: CGFloat) -> (AnyView, NSSize)? {
        let panel: MemoryPanel
        switch name {
        case "memoryTraceReady":
            let view = MemoryTracePage(start: .init(.concept, "warm white"), end: .init(.concept, "cotton paper"))
                .environmentObject(MemoryDesk()).environmentObject(model.memoryShelf)
                .environment(\.narrowPage, width < 760).padding(18)
                .frame(width: width, height: height, alignment: .top)
            return (AnyView(view), NSSize(width: width, height: height))
        case "memoryCard":
            return (AnyView(MemoryActivityWidget().padding(16)), NSSize(width: 266, height: 232))
        case "memoryPair":
            return (AnyView(WidgetBody(item: BoardItem(.memory), style: .standard, size: .tall).padding(16)), NSSize(width: 320, height: 519))
        case "memoryCopies": panel = .copies(nil)
        case "memoryQwen":
            let card = MemoryEmbeddingsEditor(settings: .constant(.init(provider: .localQwen))).padding(18)
                .frame(width: 510, height: 440, alignment: .top)
            return (AnyView(card), NSSize(width: 510, height: 440))
        case "memorySetup": panel = .settings
        case "memoryAdd": panel = .entry
        case "memoryImport": panel = .files
        case "memoryExport": panel = .export
        case "memoryInspect":
            guard let fact = model.memoryShelf.overview?.recent.first else { return nil }
            panel = .fact(fact.id)
        case "memoryReceipt", "memoryChanges":
            guard let receipt = model.memoryShelf.overview?.receipts.first else { return nil }
            panel = .receipt(receipt.id)
        case "memorySource":
            guard let key = model.memoryShelf.overview?.recent.first?.evidence.first?.source else { return nil }
            panel = .source(key)
        default:
            let destination: MemoryDestination
            switch name {
            case "memoryReview": destination = .review
            case "memoryConflicts": destination = .conflicts
            case "memoryHistory": destination = .log
            case "memorySources": destination = .access
            case "memoryTimeline": destination = .timeline
            case "memoryAtlas": destination = .atlas
            case "memoryTrace": destination = .trace
            case "memorySearch": destination = .find
            default: return nil
            }
            let desk = MemoryDesk()
            desk.open(destination)
            let content = MemoryContent(shelf: model.memoryShelf)
                .environmentObject(desk)
                .environment(\.narrowPage, width < 760)
                .padding(18)
            return (AnyView(content), NSSize(width: width, height: height))
        }
        return (AnyView(MemorySheet(panel: panel).environmentObject(MemoryDesk()).environmentObject(model.memoryShelf)), .zero)
    }
}
#endif
