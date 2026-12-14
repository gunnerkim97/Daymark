import SwiftUI
import DaymarkCore

/// A short-lived import session. Neither a source choice nor an unchecked
/// reminder is saved. Closing the sheet cancels outstanding reads.
@Observable @MainActor
final class ReminderFlow {
    enum Stage {
        case welcome
        case lists([ReminderListChoice])
        case review(ReminderListChoice, ReminderImport.Review)
        case receipt(Triage.Creation)
    }
    enum Activity: String {
        case lists = "Looking for lists…"
        case pending = "Checking reminders…"
        case verifying = "Checking your selection…"
        case writing = "Adding tasks…"
        case undoing = "Undoing copy…"
    }

    private let reader: any ReminderReading
    @ObservationIgnored private var worker: Task<Void, Never>?
    private(set) var stage: Stage
    private(set) var activity: Activity?
    private(set) var issue: String?
    private(set) var didUndo = false
    private(set) var cleared = 0
    var selected: Set<UUID> {
        didSet { if oldValue != selected { cleared = 0 } }
    }
    var projectID: UUID?
    var timing: ReminderImport.Timing = .deadline
    var busy: Bool { activity != nil }
    var writing: Bool { activity == .writing || activity == .undoing }

    init(projectID: UUID? = nil, reader: any ReminderReading = AppleReminderReader(),
         stage: Stage = .welcome, selected: Set<UUID> = []) {
        self.reader = reader
        self.stage = stage
        self.projectID = projectID
        self.selected = selected
    }

    func chooseList(_ workspace: Workspace) {
        perform(.lists, workspace: workspace) {
            let choices = try await self.reader.lists()
            try Task.checkCancellation()
            self.selected = []
            self.stage = .lists(choices)
        }
    }

    func load(_ list: ReminderListChoice, workspace: Workspace) {
        let service = ReminderImport(database: workspace.db)
        perform(.pending, workspace: workspace) {
            let records = try await self.reader.pending(in: list)
            try Task.checkCancellation()
            let next = try await Task.detached(priority: .userInitiated) {
                try service.preview(records)
            }.value
            try Task.checkCancellation()
            if case .review(let prior, let previous) = self.stage, prior.id == list.id {
                let total = self.selected.count
                self.selected = next.preserving(self.selected, from: previous)
                self.cleared = total - self.selected.count
            } else {
                self.selected = []
            }
            self.stage = .review(list, next)
        }
    }

    func copy(_ workspace: Workspace) {
        guard case .review(let list, let review) = stage, !selected.isEmpty, !busy else { return }
        let service = ReminderImport(database: workspace.db)
        let timing = timing, selection = selected, destination = projectID
        let project = destination.flatMap { workspace.item(Project.self, id: $0) }
        guard destination == nil || (workspace.enabled(.projects) && project?.archived == false) else {
            issue = "The project is unavailable. Choose an active project or No project."
            return
        }
        perform(.verifying, workspace: workspace) {
            let current = try await self.reader.pending(in: list)
            try Task.checkCancellation()
            guard workspace.enabled(.tasks), destination == nil || workspace.enabled(.projects) else {
                throw DaymarkError("Check your module settings before copying reminders.")
            }
            self.activity = .writing
            let result = try await Task.detached(priority: .userInitiated) {
                try service.apply(review, selected: selection, current: current, timing: timing, project: project)
            }.value
            self.stage = .receipt(result)
            self.selected = []
            workspace.reload()
        }
    }

    func open(_ id: UUID, in workspace: Workspace) {
        guard case .receipt(let receipt) = stage, receipt.tasks.contains(where: { $0.id == id }),
              workspace.enabled(.tasks), !busy else { return }
        workspace.tick()
        guard let current = workspace.item(WorkItem.self, id: id) else {
            issue = "This task is no longer available."
            return
        }
        workspace.editTask(current)
    }

    func undo(_ workspace: Workspace) {
        guard case .receipt(let receipt) = stage, !didUndo else { return }
        let triage = Triage(database: workspace.db)
        perform(.undoing, workspace: workspace) {
            try await Task.detached(priority: .userInitiated) {
                try triage.undo(receipt)
            }.value
            workspace.reload()
            self.didUndo = true
            workspace.toast("Reminder copies removed")
        }
    }

    func cancelRead() {
        guard !writing else { return }
        worker?.cancel()
    }

    private func perform(_ operation: Activity, workspace: Workspace,
                         work: @escaping @MainActor () async throws -> Void) {
        guard !busy, workspace.enabled(.tasks) else { return }
        issue = nil
        cleared = 0
        activity = operation
        worker = Task { @MainActor in
            defer { activity = nil; worker = nil }
            do {
                try Task.checkCancellation()
                try await work()
            } catch is CancellationError {
                return
            } catch {
                if let failure = error as? ReminderReadFailure, failure == .permission || failure == .source {
                    stage = .welcome
                    selected = []
                }
                issue = error.localizedDescription
                workspace.reload()
            }
        }
    }
}
