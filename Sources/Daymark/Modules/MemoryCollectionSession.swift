import AppKit
import SwiftUI
import DaymarkCore

/// The selection and both text versions live only for the current sheet.
@MainActor final class MemoryCollectionSession: ObservableObject, Identifiable {
    enum Section: String, CaseIterable {
        case all = "All", ready = "Available", review = "Issues", picked = "Selected"
    }
    enum Step: Equatable {
        case files, detail(UUID), confirm
    }

    let id = UUID()
    let previous: MemoryCollection.Summary?
    @Published var project: UUID?
    @Published private(set) var plan: MemoryCollection.Plan?
    @Published private(set) var selected = Set<UUID>()
    @Published var section = Section.all
    @Published private(set) var status: MemoryCollection.Status?
    @Published var term = ""
    @Published var step = Step.files {
        didSet {
            if case .detail(let id) = step { lastViewed = id }
        }
    }
    private(set) var lastViewed: UUID?
    @Published private(set) var busy = false
    @Published private(set) var applying = false
    @Published private(set) var finished = false
    @Published private(set) var verifiedRevision: Int
    @Published private(set) var error: String?
    private var operation: Task<Void, Never>?
    private var generation = UUID()

    init(_ previous: MemoryCollection.Summary?, project: UUID?, revision: Int) {
        self.previous = previous
        self.project = previous == nil ? project : previous?.projectID
        verifiedRevision = revision
    }

    var chosen: [MemoryCollection.Row] {
        plan?.rows.filter { selected.contains($0.id) } ?? []
    }
    private var matching: [MemoryCollection.Row] {
        guard let plan else { return [] }
        let filter = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filter.isEmpty else { return plan.rows }
        return plan.rows.filter { $0.relativeName.localizedCaseInsensitiveContains(filter) }
    }

    var visible: [MemoryCollection.Row] {
        if let status { return matching.filter { $0.status == status } }
        return matching.filter { includes($0, section: section) }
    }

    func filter(_ status: MemoryCollection.Status?) {
        section = .all
        term = ""
        self.status = status
    }

    func showSelection() {
        filter(nil)
        section = .picked
    }

    private func includes(_ row: MemoryCollection.Row, section: Section) -> Bool {
        switch section {
        case .all: true
        case .ready: row.selectable
        case .review: row.issue != nil
        case .picked: selected.contains(row.id)
        }
    }

    func count(_ section: Section) -> Int {
        matching.filter { includes($0, section: section) }.count
    }

    func toggle(_ row: MemoryCollection.Row) {
        guard row.selectable, !busy else { return }
        if selected.contains(row.id) { selected.remove(row.id) } else { selected.insert(row.id) }
    }

    func selectVisible() { selected.formUnion(visible.filter(\.selectable).map(\.id)) }
    func clear() { selected.removeAll() }

    var currentRow: MemoryCollection.Row? {
        guard case .detail(let id) = step else { return nil }
        return plan?.rows.first { $0.id == id }
    }

    func adjacent(_ distance: Int) -> UUID? {
        let files = visible
        guard case .detail(let id) = step, let position = files.firstIndex(where: { $0.id == id }),
              files.indices.contains(position + distance) else { return nil }
        return files[position + distance].id
    }

    func inspect(_ row: MemoryCollection.Row) { step = .detail(row.id) }

    func setAndContinue() {
        guard let row = currentRow, row.selectable else { return }
        let next = adjacent(1)
        toggle(row)
        step = next.map(Step.detail) ?? .files
    }

    private func reset() {
        step = .files
        lastViewed = nil
        selected = []
        filter(nil)
        plan = nil
        error = nil
    }

    func stop() {
        guard !applying else { return }
        generation = UUID()
        operation?.cancel()
        operation = nil
        busy = false
        reset()
    }

    func inspectFolder(_ url: URL, model: Workspace) {
        guard !busy, model.enabled(.memory), model.memoryPolicy?.enabled == true,
              model.memoryPolicy?.providers.contains(.documents) == true else { return }
        stop()
        busy = true
        let ticket = generation, target = project, prior = previous, revision = model.revision
        operation = Task { [weak self] in
            defer {
                if self?.generation == ticket { self?.busy = false; self?.operation = nil }
            }
            do {
                let preview = try await model.memoryJob {
                    try $0.previewCollection(url, project: target, refreshing: prior)
                }
                guard let self, self.generation == ticket else { return }
                self.verifiedRevision = revision
                self.plan = preview
            } catch {
                if self?.generation == ticket && !Task.isCancelled { self?.error = error.localizedDescription }
            }
        }
    }

    /// Hide the preview until the latest workspace access is confirmed.
    /// Only a fresh selection can recover from an invalidated review.
    func validate(model: Workspace) async {
        let revision = model.revision
        guard !applying, let plan, revision != verifiedRevision else { return }
        do {
            try await model.memoryJob { try $0.validateCollection(plan) }
            guard !Task.isCancelled, self.plan?.id == plan.id, model.revision == revision else { return }
            verifiedRevision = revision
        } catch {
            guard !Task.isCancelled, self.plan?.id == plan.id, model.revision == revision else { return }
            reset()
            self.error = error.localizedDescription
        }
    }

    func apply(model: Workspace) {
        guard let plan, step == .confirm, !busy, verifiedRevision == model.revision,
              plan.issue(selecting: selected) == nil else { return }
        busy = true
        applying = true
        let selection = selected
        Task {
            defer { applying = false; busy = false }
            do {
                let outcome = try await model.memoryJob { try $0.applyCollection(plan, selected: selection) }
                reset()
                finished = true
                model.reload()
                let message: String
                if outcome.replaced == 0 {
                    message = outcome.added == 1 ? "Saved one file" : "Saved \(outcome.added) files"
                } else if outcome.added == 0 {
                    message = outcome.replaced == 1 ? "Updated one copy" : "Updated \(outcome.replaced) copies"
                } else {
                    message = "Added \(outcome.added) and updated \(outcome.replaced) files"
                }
                model.toast(message)
            } catch {
                reset()
                self.error = error.localizedDescription
            }
        }
    }

    static func choose() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.prompt = "Inspect folder"
        panel.message = "Choose one local folder. You’ll review each copy before saving."
        return panel.runModal() == .OK ? panel.url : nil
    }
}
