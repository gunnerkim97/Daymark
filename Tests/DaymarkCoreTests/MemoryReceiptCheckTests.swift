import XCTest
@testable import DaymarkCore

final class MemoryReceiptCheckTests: XCTestCase {
    private func fixture(scope: UUID? = nil) throws -> MemoryService {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let service = MemoryService(database: try Database(url: directory.appendingPathComponent("Changes.sqlite")))
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.statements, .library, .projects]
        policy.embedding = .init(provider: .off)
        policy.allowTools = true
        policy.toolProjectID = scope
        try service.configure(policy)
        return service
    }

    private func choice(_ object: String, for subject: String = "Binder", project: UUID? = nil) throws -> MemoryEntry {
        try .init(subject: subject, predicate: "uses storage", object: object, category: .decision, projectID: project)
    }

    func testNewAndClearedConflictsRequireFreshContextWithoutTouchingHistory() async throws {
        let memory = try fixture()
        try memory.add(choice("First edition"))
        let initial = try await memory.retrieve(.init("Binder", session: true))
        let id = initial.receipt.id
        XCTAssertEqual(initial.facts.count, 1)
        let tools = MemoryService(database: try Database(url: memory.database.url), access: .tools)
        let fresh = try tools.checkReceipt(id)
        XCTAssertEqual(fresh.items.map(\.status), [.current])
        XCTAssertEqual(fresh.remaining, initial)
        XCTAssertEqual(fresh.estimatedTokens, 0)
        XCTAssertEqual(fresh.context, "")
        try memory.add(choice("Second edition"))
        let changed = try tools.checkReceipt(id)
        XCTAssertEqual(changed.items.map(\.id), [1])
        XCTAssertEqual(changed.items.map(\.status), [.newConflict])
        XCTAssertEqual(changed.unchanged, 0)
        XCTAssertTrue(changed.context.contains("\"conflict\":true"))
        XCTAssertFalse(changed.context.contains("Second edition"))
        XCTAssertEqual(changed.included, Set(initial.facts.map(\.id)))
        XCTAssertTrue(try tools.explain(id).context.isEmpty)
        XCTAssertEqual(try tools.receipts().map(\.id), [id])
        let conflict = try await tools.retrieve(.init("Binder"))
        XCTAssertEqual(conflict.facts.count, 2)
        let other = try XCTUnwrap(conflict.facts.first { $0.object.name == "Second edition" })
        try memory.review(other, as: .reject)
        let resolved = try tools.checkReceipt(conflict.receipt.id)
        XCTAssertEqual(resolved.unavailable, 1)
        XCTAssertEqual(resolved.updated, 1)
        XCTAssertEqual(resolved.items.first { $0.status == .clearedConflict }?.fact?.object.name, "First edition")
        XCTAssertNil(resolved.items.first { $0.status == .unavailable }?.fact)
        XCTAssertFalse(resolved.context.contains("\"conflict\""))
        XCTAssertFalse(resolved.context.contains(other.id))
        XCTAssertEqual(try tools.explain(id).context, initial.context)
    }

    func testEstablishedCorrectionChainShowsOnlyTheLatestCitation() async throws {
        let service = try fixture()
        try service.add(choice("Papyrus"))
        let brief = try await service.retrieve(.init("Binder", session: true))
        let old = try XCTUnwrap(brief.facts.first)
        try service.correct(old, object: "Vellum", details: "Private draft from the last print run")
        let intermediate = try XCTUnwrap(service.timeline(filter: .current).first)
        try service.correct(intermediate, object: "Recycled pulp", details: "Approved by the printer")
        let update = try service.checkReceipt(brief.receipt.id)
        XCTAssertEqual(update.items.map(\.status), [.replaced])
        XCTAssertEqual(update.items.first?.fact?.object.name, "Recycled pulp")
        XCTAssertEqual(update.items.first?.fact?.trust, .statement)
        XCTAssertEqual(update.context.components(separatedBy: "\n").count, 2)
        XCTAssertTrue(update.context.contains("Approved by the printer"))
        for text in ["Private draft", "Vellum", "Papyrus", old.id, intermediate.id] {
            XCTAssertFalse(update.context.contains(text))
        }
        let latest = try XCTUnwrap(update.items.first?.fact)
        try service.review(latest, as: .forget)
        let withdrawn = try service.checkReceipt(brief.receipt.id)
        XCTAssertEqual(withdrawn.unavailable, 1)
        XCTAssertEqual(withdrawn.context, "")
        XCTAssertTrue(withdrawn.remaining.context.isEmpty)
    }

    func testMultiplePositionsShareOneReplacementAndAnUnchangedLineCostsNothing() async throws {
        let memory = try fixture()
        for subject in ["Pencil case", "Pencil drawer", "Pencil tray"] {
            try memory.add(choice("Stationery", for: subject))
        }
        let brief = try await memory.retrieve(.init("Pencil", budget: .extended))
        XCTAssertEqual(brief.facts.count, 3)
        let winner = brief.facts[2]
        for row in brief.facts.prefix(2) {
            try memory.review(row, as: .replace, replacement: winner)
        }
        let update = try memory.checkReceipt(brief.receipt.id)
        XCTAssertEqual(update.items.map(\.status), [.replaced, .replaced, .current])
        XCTAssertEqual(update.remaining.facts, [winner])
        XCTAssertEqual(update.context, "")
        XCTAssertEqual(update.omitted, 0)
        try memory.review(winner, as: .confirm)
        let changed = try memory.checkReceipt(brief.receipt.id)
        XCTAssertEqual(changed.items.map(\.status), [.replaced, .replaced, .revised])
        XCTAssertEqual(changed.context.components(separatedBy: "\n").count, 2)
        XCTAssertEqual(changed.included, [winner.id])
        XCTAssertTrue(changed.context.contains("confirmed"))
        XCTAssertEqual(changed.remaining.context, "")
    }

    func testChangedEvidenceAndRemovalNeverDiscloseAnOldPassage() async throws {
        let service = try fixture()
        var note = Note(title: "Ferry", body: "Willow uses Marble.\nSecret line from a previous edition.")
        try service.database.save(note)
        let brief = try await service.retrieve(.init("Willow", limit: 1))
        XCTAssertEqual(brief.facts.first?.object.name, "Marble")
        note.body = "Willow uses Marble.\nUpdated edition."
        try service.database.save(note)
        let revised = try service.checkReceipt(brief.receipt.id)
        XCTAssertEqual(revised.items.map(\.status), [.revised])
        XCTAssertTrue(revised.context.contains("Willow"))
        XCTAssertFalse(revised.context.contains("Secret line"))
        XCTAssertEqual(revised.remaining.context, "")
        note.tags = ["private"]
        try service.database.save(note)
        let hidden = try service.checkReceipt(brief.receipt.id)
        XCTAssertEqual(hidden.items.map(\.status), [.unavailable])
        XCTAssertNil(hidden.items.first?.fact)
        XCTAssertEqual(hidden.context, "")
        XCTAssertEqual(hidden.omitted, 0)
        var settings = try MemoryPolicy.current(service.database)
        settings.allowTools = false
        try service.configure(settings)
        let tools = MemoryService(database: service.database, access: .tools)
        XCTAssertThrowsError(try tools.checkReceipt(brief.receipt.id))
    }

    func testScopedReceiptsCannotBeOpenedByGuessingOrOmittingAProject() async throws {
        let allowed = Project(name: "Studio")
        let outside = Project(name: "Warehouse")
        let service = try fixture(scope: allowed.id)
        try service.database.save(allowed)
        try service.database.save(outside)
        try service.add(choice("Visible", project: allowed.id))
        try service.add(choice("Unrelated", project: outside.id))
        let tools = MemoryService(database: service.database, access: .tools)
        let open = try await tools.retrieve(.init("Binder"))
        let closed = try await service.retrieve(.init("Binder", project: outside.id))
        let global = try await service.retrieve(.init("Binder"))
        XCTAssertEqual(try tools.checkReceipt(open.receipt.id).unchanged, 1)
        XCTAssertThrowsError(try tools.checkReceipt(open.receipt.id, project: outside.id))
        XCTAssertThrowsError(try tools.checkReceipt(closed.receipt.id))
        XCTAssertThrowsError(try tools.checkReceipt(global.receipt.id))
        XCTAssertThrowsError(try service.checkReceipt(global.receipt.id, project: allowed.id))
        XCTAssertThrowsError(try tools.checkReceipt(UUID()))
    }

    func testBudgetsBoundUpdatedCitationsWithoutLosingPositions() async throws {
        let memory = try fixture()
        for i in 1...12 {
            try memory.add(choice("교정 \(i) " + String(repeating: "서류", count: 46), for: "Archive \(i)"))
        }
        let brief = try await memory.retrieve(.init("Archive", budget: .extended))
        XCTAssertGreaterThan(brief.facts.count, 4)
        for fact in brief.facts { try memory.review(fact, as: .confirm) }
        for budget in MemoryBudget.allCases {
            let update = try memory.checkReceipt(brief.receipt.id, budget: budget)
            XCTAssertLessThanOrEqual(update.estimatedTokens, budget.rawValue)
            XCTAssertEqual(update.estimatedTokens, MemoryContext.estimate(update.context.utf8.count))
            XCTAssertEqual(update.updated, brief.facts.count)
            XCTAssertEqual(update.omitted + update.included.count, update.updated)
            XCTAssertEqual(update.items.map(\.id), Array(1...update.updated))
            if budget == .compact { XCTAssertGreaterThan(update.omitted, 0) }
            if budget == .extended { XCTAssertEqual(update.omitted, 0) }
        }
    }
}
