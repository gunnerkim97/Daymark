import SwiftUI
import DaymarkCore

struct SavedViewLink: View {
    @EnvironmentObject private var model: Workspace
    let rule: TaskViewRule
    let height: CGFloat
    @State private var hover = false
    @State private var count: Int?
    private struct CountInput: Equatable {
        let rule: TaskViewRule
        let tasks: UUID?
        let projects: UUID?
        let today: Date
    }
    var body: some View {
        let active = model.page == .tasks && model.location.section != .taskMap && model.selection == rule.id
        let issue = rule.issue(projects: model.projects)
        Button { model.go(.tasks, id: rule.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: rule.taskViewSymbol).font(.system(size: 13)).frame(width: 19)
                    .foregroundStyle(rule.taskViewTint)
                Text(rule.name).lineLimit(1).truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if issue == nil {
                    SidebarValue(count.map(String.init) ?? "…")
                } else {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.amber).frame(width: 16)
                }
            }.frame(height: height).padding(.horizontal, 10)
                .background(active ? Color.brand.opacity(0.1) : hover ? Color.mutedInk.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.help(issue ?? rule.name)
            .accessibilityAddTraits(active ? .isSelected : [])
            .task(id: CountInput(rule: rule, tasks: model.stamp(WorkItem.self), projects: model.stamp(Project.self),
                                 today: Calendar.current.startOfDay(for: model.now))) {
                let tasks = model.tasks, projects = model.projects, now = model.now, view = rule
                if tasks.count < 300 {
                    count = view.count(tasks, projects: projects, now: now)
                } else {
                    let worker = Task.detached(priority: .utility) { view.count(tasks, projects: projects, now: now) }
                    let fresh = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
                    if !Task.isCancelled { count = fresh }
                }
            }
            .contextMenu {
                CopyRecordLink(.view, rule.id)
                Button("Manage views…", systemImage: "rectangle.stack") { model.modal = .views }
            }
    }
}
