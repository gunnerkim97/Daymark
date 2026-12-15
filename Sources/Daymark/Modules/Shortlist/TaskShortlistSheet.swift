import SwiftUI
import DaymarkCore

/// Keep the reviewed inputs beside the comparisons. A later task edit must
/// never inherit a decision made about an earlier version of the same row.
struct ShortlistReview {
    var changeID = UUID()
    var plan: TaskShortlist
    let originals: [UUID: WorkItem]

    init(_ plan: TaskShortlist, tasks: [WorkItem]) {
        self.plan = plan
        let ids = Set(plan.ids)
        originals = Dictionary(tasks.filter { ids.contains($0.id) }.map { ($0.id, $0) },
                               uniquingKeysWith: { first, _ in first })
    }

    func current(in graph: TaskDependencies) -> Bool {
        plan.ids.allSatisfy { id in
            guard let task = graph.items[id], let original = originals[id],
                  !task.isDone, !graph.blocked(task) else { return false }
            return task == original || (try? Self.sameVersion(task, original)) == true
        }
    }

    // Records use second-precision instants on disk. A freshly created task
    // can still have fractional seconds in the workspace until its next reload.
    private static func sameVersion(_ task: WorkItem, _ other: WorkItem) throws -> Bool {
        let encoder = Database.encoder()
        return try encoder.encode(task) == encoder.encode(other)
    }

    func selection(in db: Database, visible: [WorkItem]) throws -> Set<UUID> {
        guard plan.isSettled, plan.guaranteed.count == plan.target else {
            throw DaymarkError("Finish comparing the remaining tasks first.")
        }
        let changed = DaymarkError("The tasks changed. Return to the list and start a new shortlist.")
        guard Set(plan.ids).isSubset(of: visible.lazy.map(\.id)) else { throw changed }
        return try db.transaction {
            guard try db.all(Preferences.self, limit: 1).first?.disabled.contains(.tasks) != true else {
                throw DaymarkError("Tasks is disabled.")
            }
            var checked = Set<UUID>()
            for id in plan.ids {
                guard let task = originals[id], let latest = try db.get(WorkItem.self, id: id),
                      !latest.isDone, try Self.sameVersion(task, latest) else { throw changed }
                for prerequisite in latest.waitsFor where checked.insert(prerequisite).inserted {
                    guard try db.get(WorkItem.self, id: prerequisite)?.isDone == true else { throw changed }
                }
            }
            return Set(plan.guaranteed)
        }
    }
}

struct TaskShortlistSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let tasks: [WorkItem]
    private let apply: (Set<UUID>) -> Void
    @State private var selected: Set<UUID>
    @State private var review: ShortlistReview?
    @State private var places: Int?
    @State private var issue: String?
    @State private var reset = false

    init(tasks: [WorkItem], selected: Set<UUID> = [], initial: TaskShortlist? = nil,
         apply: @escaping (Set<UUID>) -> Void) {
        self.tasks = tasks
        self.apply = apply
        _selected = State(initialValue: selected)
        _review = State(initialValue: initial.map { ShortlistReview($0, tasks: tasks) })
        _places = State(initialValue: initial?.target)
    }

    var body: some View {
        let current = review?.current(in: model.dependencies) ?? true
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "rectangle.split.2x1").font(.title2).foregroundStyle(.brand)
                Text("Choose between two").font(.system(size: 19, weight: .semibold))
                Spacer()
                if let review, current {
                    InfoTag("\(review.plan.guaranteed.count) of \(review.plan.target) confirmed",
                            symbol: "checkmark.circle", color: .good)
                }
            }
            if !current {
                EmptyPanel("The list changed", symbol: "arrow.triangle.2.circlepath",
                           message: "A task changed or a prerequisite is no longer complete. Review the latest tasks before comparing again.")
                Divider()
                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Review tasks") { review = nil }.buttonStyle(.borderedProminent)
                }
            } else if let review {
                // SwiftUI can retain a shortcut's earlier button action when
                // its label stays the same. Bind every key to this exact pair.
                comparison(review).id(review.changeID)
            } else {
                ShortlistPicker(tasks: tasks, selected: selected, places: $places, start: begin)
            }
        }
        .padding(20).frame(width: 578, height: 512)
        .foregroundStyle(.ink).tint(.brand).background(.canvas)
        .alert("Check the shortlist", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {
            Button("OK") { issue = nil }
        } message: { Text(issue ?? "") }
        .confirmationDialog("Start over?", isPresented: $reset, titleVisibility: .visible) {
            Button("Clear comparisons", role: .destructive) { review = nil }
            Button("Cancel", role: .cancel) {}
        } message: { Text("You can change the task pool and number of places. Your task records stay as they are.") }
    }

    @ViewBuilder private func comparison(_ draft: ShortlistReview) -> some View {
        let plan = draft.plan
        ShortlistComparison(review: draft) { winner, other in
            update(draft) { try $0.prefer(winner, over: other) }
        }
        Divider()
        HStack(spacing: 10) {
            Button("Start over") {
                if plan.canUndo { reset = true } else { review = nil }
            }.buttonStyle(.link)
            Button("Undo", systemImage: "arrow.uturn.backward") { update(draft) { $0.undo() } }
                .keyboardShortcut("z", modifiers: .command).disabled(!plan.canUndo)
                .help("Undo the last choice or skip (⌘Z)")
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            if plan.isSettled {
                Button(plan.target == 1 ? "Select task" : "Select \(plan.target) tasks") { finish(draft) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .help("Replace the current selection in Tasks (⌘Return)")
            } else if plan.next == nil {
                Button("Review skipped") { update(draft) { $0.resumeSkipped() } }
                    .keyboardShortcut("s", modifiers: []).help("Bring back skipped comparisons (S)")
            } else {
                Button("Skip") { update(draft) { $0.skip() } }
                    .keyboardShortcut("s", modifiers: []).help("Keep both tasks in contention (S)")
            }
        }
    }

    private func begin(_ pool: [WorkItem], target: Int) {
        do {
            let plan = try TaskShortlist(ids: pool.map(\.id), target: target)
            review = ShortlistReview(plan, tasks: pool)
            selected = Set(plan.ids)
            places = target
        } catch { issue = error.localizedDescription }
    }

    private func update(_ draft: ShortlistReview, action: (inout TaskShortlist) throws -> Void) {
        guard review?.plan == draft.plan else { return }
        var edited = draft
        do {
            try action(&edited.plan)
            edited.changeID = UUID()
            review = edited
        } catch { issue = error.localizedDescription }
    }

    private func finish(_ draft: ShortlistReview) {
        guard review?.plan == draft.plan, model.enabled(.tasks) else { return }
        do {
            let ids = try draft.selection(in: model.db, visible: tasks)
            apply(ids)
            dismiss()
        } catch {
            model.reload()
            issue = error.localizedDescription
        }
    }
}
