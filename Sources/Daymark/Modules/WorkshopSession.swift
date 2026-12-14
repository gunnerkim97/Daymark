import DaymarkCore
import SwiftUI

extension Workspace {
    var workshopAvailable: Bool { enabled(.workshop) && enabled(.tasks) && enabled(.library) }

    func undoWorkshop(_ batch: WorkshopRun) {
        guard workshopAvailable else { return }
        if write({ try WorkshopService(database: $0).undo(batch) }) { toast("Undid the task batch") }
    }
}

enum WorkshopStage: Int, Identifiable, CaseIterable {
    case notes, actions, route, review
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .notes: "Notes"
        case .actions: "Actions"
        case .route: "Routes"
        case .review: "Review"
        }
    }
    var symbol: String {
        switch self {
        case .notes: "doc.on.doc"
        case .actions: "text.line.first.and.arrowtriangle.forward"
        case .route: "arrow.triangle.branch"
        case .review: "checklist"
        }
    }
    var color: Color {
        switch self {
        case .notes: .brand
        case .actions: .iris
        case .route: .tide
        case .review: .good
        }
    }
    var next: WorkshopStage? { WorkshopStage(rawValue: rawValue + 1) }
}

extension WorkshopRecipe.Extraction {
    var title: String {
        switch self {
        case .actions: "Open actions"
        case .meeting: "Meeting actions"
        case .checkboxes: "Unchecked boxes"
        case .marked: "Marked lines"
        case .list: "List items"
        }
    }
    var symbol: String {
        switch self {
        case .actions: "line.3.horizontal.decrease.circle"
        case .meeting: "person.2"
        case .checkboxes: "checklist"
        case .marked: "text.badge.plus"
        case .list: "list.bullet"
        }
    }
    var explanation: String {
        switch self {
        case .actions: "Find unlinked meeting actions, empty checkboxes and lines starting with your marker."
        case .meeting: "Keep unlinked actions with their owners and deadlines. Skip discussion and decisions."
        case .checkboxes: "Match empty boxes such as - [ ] or ☐. Keep the original checklist intact."
        case .marked: "Use the text after your marker at the start of a line or list item. Case doesn’t matter."
        case .list: "Use bullets, numbered items and empty checkboxes. Skip checked and cancelled items."
        }
    }
}

enum WorkshopStarter: String, Identifiable, CaseIterable {
    case meetings, mixed, checklist
    var id: String { rawValue }
    var recipe: WorkshopRecipe {
        switch self {
        case .meetings: return WorkshopRecipe(name: "Meeting follow-up", extraction: .meeting)
        case .mixed:
            var value = WorkshopRecipe(name: "Sort by urgency")
            value.branches = [
                .init(tag: "urgent", destination: .init(minutes: 15, priority: 3)),
                .init(tag: "later", destination: .init(minutes: 45, priority: 1))
            ]
            return value
        case .checklist:
            var value = WorkshopRecipe(name: "Quick checklist", extraction: .checkboxes)
            value.fallback.minutes = 15
            return value
        }
    }
    var message: String {
        switch self {
        case .meetings: "Keep owners and due dates. Link each task to its meeting."
        case .mixed: "Give urgent notes high priority and set more time aside for later."
        case .checklist: "Turn unchecked boxes into 15-minute tasks. Skip finished items."
        }
    }
    var color: Color {
        switch self {
        case .meetings: .brand
        case .mixed: .tide
        case .checklist: .iris
        }
    }
}

@MainActor
final class WorkshopSession: ObservableObject, Identifiable {
    let id = UUID()
    private let startingPoint: WorkshopRecipe
    @Published var recipe: WorkshopRecipe
    @Published private(set) var saved: WorkshopRecipe?
    @Published var stage: WorkshopStage
    @Published private(set) var catalog: WorkshopCatalog?
    @Published private(set) var issue: String?
    @Published private(set) var working = false
    @Published private(set) var requestID = UUID()
    @Published private(set) var revision: Int
    @Published private(set) var changes = WorkshopChanges()
    @Published private var built: WorkshopPlan?

    struct Request: Equatable {
        let recipe: WorkshopRecipe
        let refresh: UUID
    }

    init(_ recipe: WorkshopRecipe, saved: Bool, stage: WorkshopStage, revision: Int) {
        self.startingPoint = recipe
        self.recipe = recipe
        self.saved = saved ? recipe : nil
        self.stage = stage
        self.revision = revision
    }

    var request: Request { Request(recipe: recipe, refresh: requestID) }
    var plan: WorkshopPlan? { built?.recipe == recipe ? built : nil }
    var review: WorkshopReview? { plan?.review(changes) }
    var dirty: Bool { recipe != (saved ?? startingPoint) || changes != WorkshopChanges() }
    var selectedNotes: [WorkshopSource] { catalog?.selected(by: recipe) ?? [] }

    func build(_ model: Workspace) async {
        let target = request
        let existing = saved
        let url = model.db.url
        let first = catalog == nil
        let previous = built
        issue = nil
        working = true
        if !first { try? await Task.sleep(for: .milliseconds(125)) }
        guard !Task.isCancelled, request == target, revision == model.revision, model.workshopAvailable else { return }
        do {
            let (catalog, result) = try await Task.detached(priority: .userInitiated) {
                let service = WorkshopService(database: try Database(url: url))
                do {
                    let plan = try service.preview(target.recipe, replacing: existing)
                    return (plan.catalog, Result<WorkshopPlan, Error>.success(plan))
                } catch {
                    let catalog = try service.catalog(pinning: target.recipe.noteIDs)
                    return (catalog, Result<WorkshopPlan, Error>.failure(error))
                }
            }.value
            guard !Task.isCancelled, request == target, revision == model.revision, model.workshopAvailable else { return }
            self.catalog = catalog
            let next = try result.get()
            // A rename or a save can keep reviewed exceptions. A change to
            // inputs, routes or task fields requires a fresh selection.
            if previous?.proposals != next.proposals { changes = .init() }
            built = next
        } catch {
            guard !Task.isCancelled, request == target, revision == model.revision else { return }
            built = nil
            issue = error.localizedDescription
            changes = .init()
        }
        working = false
    }

    func clearPreview() {
        changes = .init()
        built = nil
        catalog = nil
        issue = nil
    }

    func refresh(_ model: Workspace) {
        clearPreview()
        revision = model.revision
        requestID = UUID()
    }

    func save(_ model: Workspace) {
        guard model.workshopAvailable, revision == model.revision else { return }
        do {
            try WorkshopService(database: model.db).save(recipe, replacing: saved)
            saved = recipe
            model.reload()
            revision = model.revision
            requestID = UUID()
            model.toast("Recipe saved")
        } catch { model.report(error) }
    }

    func setSelection(_ ids: Set<String>, include: Bool) {
        var updated = changes
        if include { updated.excluded.subtract(ids) }
        else { updated.excluded.formUnion(ids) }
        update(updated, allowing: include ? ids : [])
    }

    func edit(_ row: WorkshopReview.Row, _ output: WorkshopProposal.Output) {
        var updated = changes
        updated.edits[row.id] = output == row.proposal.original ? nil : output
        if row.state != .excluded { updated.excluded.remove(row.id) }
        update(updated, allowing: [row.id])
    }

    private func update(_ updated: WorkshopChanges, allowing ids: Set<String>) {
        guard let plan else { return }
        let before = Set(plan.review(changes).selected.map(\.id))
        let after = Set(plan.review(updated).selected.map(\.id))
        var next = updated
        // Deselecting one copy should never silently opt another one in.
        next.excluded.formUnion(after.subtracting(before).subtracting(ids))
        changes = next
    }

    func approve(in model: Workspace, selected: Set<String>) throws -> WorkshopRun {
        guard let plan, model.workshopAvailable, revision == model.revision else {
            throw DaymarkError("The workspace changed. Rebuild the preview before creating tasks.")
        }
        let batch = try WorkshopService(database: model.db).apply(plan, changes: changes, approving: selected)
        model.reload()
        model.toast(batch.entries.count == 1 ? "Created 1 task" : "Created \(batch.entries.count) tasks") { [weak model] in
            model?.undoWorkshop(batch)
        }
        return batch
    }
}
