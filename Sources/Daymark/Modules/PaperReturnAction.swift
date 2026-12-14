import DaymarkCore
import SwiftUI

/// A selection belongs to the visible Tasks list. Never take a subset
/// silently or supply extra tasks just because they share the same day.
struct PaperReturnSelection: Identifiable {
    let id = UUID()
    let day: Date
    let tasks: [WorkItem]
}

extension Workspace {
    func matchesPaperSelection(_ rows: [WorkItem], selected: Set<UUID>) -> Bool {
        guard canUsePaper, (1...PaperReturnLayout.capacity).contains(rows.count),
              selected.count == rows.count, selected == Set(rows.map(\.id)) else { return false }
        let access = paperPolicy
        return rows.allSatisfy { task in
            guard !task.isDone, access.permits(task) else { return false }
            if let id = task.projectID { return item(Project.self, id: id)?.archived == false }
            return true
        }
    }

    func preparePaperSelection(_ rows: [WorkItem], selected: Set<UUID>) throws -> PaperReturnSelection {
        guard matchesPaperSelection(rows, selected: selected) else {
            throw DaymarkError("Choose one to twelve open tasks from the current list. Private or excluded tasks can’t go on paper.")
        }
        let day = selectedDate ?? now
        // Validate against the current database, including changes from
        // other clients since the user opened this menu. No page is kept.
        _ = try paperService.proof(day: day, stock: .a4, tasks: rows)
        return PaperReturnSelection(day: day, tasks: rows)
    }
}

struct PaperReturnAction: View {
    @EnvironmentObject var model: Workspace
    let rows: [WorkItem]
    let selected: Set<UUID>
    let open: (PaperReturnSelection) -> Void

    var body: some View {
        if model.canUsePaper {
            Button("Make paper checklist…", systemImage: "doc.viewfinder") {
                do { open(try model.preparePaperSelection(rows, selected: selected)) }
                catch {
                    model.reload()
                    model.report(error)
                }
            }
            .disabled(!model.matchesPaperSelection(rows, selected: selected))
            .help("Choose up to twelve open tasks. Private or excluded tasks stay off the page.")
        }
    }
}
