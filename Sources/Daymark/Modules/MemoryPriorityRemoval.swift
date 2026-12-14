import SwiftUI
import DaymarkCore

struct MemoryPriorityRemoval: View {
    @EnvironmentObject private var model: Workspace
    @State private var saved = [MemoryPrioritySummary]()
    @State private var delete: MemoryPrioritySummary?
    @State private var error: String?
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !saved.isEmpty || error != nil {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Briefing priorities").font(.headline)
                    Text("These choices stay on this Mac when Memory is off. You can remove them even if the project has been deleted. Removal takes effect immediately.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    if let error { MemoryNotice(error) }
                    ForEach(saved) { summary in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: name(summary)).fontWeight(.medium).lineLimit(2)
                                Text(verbatim: String(summary.id.uuidString.prefix(8)))
                                    .font(.caption.monospaced()).foregroundStyle(.mutedInk)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Text(summary.count == 1 ? "1 choice" : "\(summary.count) choices")
                                .monospacedDigit().frame(width: 82, alignment: .trailing)
                            Button("Remove…", role: .destructive) { delete = summary }
                                .accessibilityLabel("Remove priorities for \(name(summary))")
                        }
                    }
                }.panel().disabled(removing)
            }
        }
        .task(id: model.revision) { await load() }
        .alert("Remove saved priorities?", isPresented: Binding(get: { delete != nil },
                                                                set: { if !$0 { delete = nil } }),
               presenting: delete) { item in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { remove(item) }
        } message: { item in
            Text("Remove every choice for \(name(item)) (\(item.id.uuidString.prefix(8)))? Your original claims and session history will stay as they are. This cannot be undone.")
        }
    }

    private func name(_ item: MemoryPrioritySummary) -> String {
        guard model.enabled(.projects), let project = model.projects.first(where: { $0.id == item.id }),
              let policy = model.memoryPolicy, policy.providers.contains(.projects),
              !policy.exclusions.contains(.init(project)), !project.archived else { return "Unavailable project" }
        return project.name
    }

    private func load() async {
        do {
            let items = try await model.memoryJob { try $0.priorityProjects() }
            if !Task.isCancelled { saved = items }
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func remove(_ item: MemoryPrioritySummary) {
        guard !removing else { return }
        removing = true
        error = nil
        Task {
            defer { removing = false }
            do {
                try await model.memoryJob { try $0.erasePriorities(item) }
                saved.removeAll { $0.id == item.id }
                model.reload()
            } catch {
                self.error = error.localizedDescription
                await load()
            }
        }
    }
}
