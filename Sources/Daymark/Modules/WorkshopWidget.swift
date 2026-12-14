import DaymarkCore
import SwiftUI

struct WorkshopWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false

    var body: some View {
        if !model.workshopAvailable {
            WorkshopWidgetAccess(glance: glance)
        } else {
            let rows = model.items(WorkshopRecipe.self)
            if let first = rows.first {
                if glance {
                    GlanceRecord(first.name, detail: "Preview tasks", symbol: first.extraction.symbol, color: .tide) {
                        preview(first)
                    }
                } else {
                    GeometryReader { area in
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(rows.prefix(3)) { recipe in
                                Button { preview(recipe) } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: recipe.extraction.symbol).foregroundStyle(.tide)
                                            .frame(width: 22)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(recipe.name).fontWeight(.medium).lineLimit(1)
                                            Text(recipe.extraction.title).font(.callout).foregroundStyle(.mutedInk).lineLimit(1)
                                        }
                                        Spacer(minLength: 0)
                                        if area.size.width >= 460 {
                                            let count = recipe.branches.count + (recipe.includeUnmatched ? 1 : 0)
                                            InfoTag(recipe.automatic ? "Latest notes" : "Picked notes", color: .tide, dense: true)
                                                .frame(width: 96, alignment: .leading)
                                            Text(count == 1 ? "1 route" : "\(count) routes")
                                                .font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
                                                .frame(width: 60, alignment: .trailing)
                                        }
                                        Image(systemName: "eye").foregroundStyle(.tide)
                                            .font(.system(size: 16)).frame(width: 20)
                                    }.frame(height: 42).contentShape(Rectangle())
                                }.buttonStyle(.plain).help("Preview \(recipe.name)")
                                    .accessibilityLabel("Preview \(recipe.name)")
                            }
                            Spacer(minLength: 0)
                            HStack {
                                Button("All recipes") { model.go(.workshop) }
                                Spacer()
                                IconButton("New recipe", "plus") { model.go(.workshop, section: .workshopNew) }
                            }
                        }
                    }.frame(height: 200)
                }
            } else if glance {
                GlanceRecord("New recipe", detail: "Turn notes into tasks", symbol: "plus", color: .tide) {
                    model.go(.workshop, section: .workshopNew)
                }
            } else {
                WorkshopWidgetPrompt(text: "Turn meeting actions and checklists into tasks. Review before creating.",
                                     action: "Browse templates") { model.go(.workshop) }
            }
        }
    }

    private func preview(_ recipe: WorkshopRecipe) {
        model.go(.workshop, id: recipe.id, section: .workshopStep(.review))
    }
}

struct WorkshopResultsWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false

    var body: some View {
        if !model.workshopAvailable {
            WorkshopWidgetAccess(glance: glance)
        } else if let batch = model.items(WorkshopRun.self).first {
            let label = batch.entries.count == 1 ? "1 approved task" : "\(batch.entries.count) approved tasks"
            if glance {
                GlanceRecord(label, detail: "Open latest batch", symbol: "checklist", color: .good) {
                    history(batch.id)
                }
            } else {
                GeometryReader { area in
                    let tasks = recentTasks(batch)
                    VStack(alignment: .leading, spacing: 11) {
                        Button { history(batch.id) } label: {
                            HStack {
                                Text(label).font(.headline.monospacedDigit()).lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.right").imageScale(.small)
                            }.foregroundStyle(.tide).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open latest batch")
                        if tasks.isEmpty {
                            Text("The tasks in this batch were removed.").foregroundStyle(.mutedInk)
                        } else {
                            ForEach(tasks.prefix(3)) { task in
                                Button { model.editTask(task) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(task.isDone ? Color.good : .mutedInk).frame(width: 15)
                                            .accessibilityLabel(task.isDone ? "Complete" : "Open")
                                        Text(task.title).lineLimit(1)
                                        Spacer(minLength: 0)
                                        if area.size.width >= 460, model.enabled(.projects), let projectID = task.projectID,
                                           let project = model.item(Project.self, id: projectID) {
                                            InfoTag(project.name, symbol: "folder", color: .project(project.tint), dense: true)
                                                .frame(maxWidth: 145, alignment: .trailing)
                                        }
                                        Text(Display.minutes(task.duration)).font(.callout.monospacedDigit())
                                            .foregroundStyle(.mutedInk).frame(width: 61, alignment: .trailing)
                                    }.frame(height: 27).contentShape(Rectangle())
                                }.buttonStyle(.plain).help("Open \(task.title)")
                            }
                        }
                        Spacer(minLength: 0)
                        Button("All batches") { history(nil) }
                    }
                }.frame(height: 200)
            }
        } else if glance {
            GlanceRecord("Browse recipes", detail: "No approved batches", symbol: "checklist", color: .tide) {
                model.go(.workshop)
            }
        } else {
            WorkshopWidgetPrompt(text: "Approved tasks will appear here. Open a recipe to preview your first batch.",
                                 action: "Browse recipes") { model.go(.workshop) }
        }
    }

    private func recentTasks(_ batch: WorkshopRun) -> [WorkItem] {
        let ids = Set(batch.entries.map(\.taskID))
        let available = Dictionary(uniqueKeysWithValues: model.tasks.filter { ids.contains($0.id) }.map { ($0.id, $0) })
        return batch.entries.compactMap { available[$0.taskID] }
    }

    private func history(_ id: UUID?) { model.go(.workshop, id: id, section: .workshopHistory) }
}

private struct WorkshopWidgetAccess: View {
    @EnvironmentObject private var model: Workspace
    let glance: Bool
    var body: some View {
        if glance {
            GlanceRecord("Open Modules", detail: "Enable Library and Tasks", symbol: "lock", color: .mutedInk) {
                model.go(.settings, section: .modules)
            }
        } else {
            WorkshopWidgetPrompt(text: "Recipes need Library and Tasks.", action: "Open Modules") {
                model.go(.settings, section: .modules)
            }
        }
    }
}

private struct WorkshopWidgetPrompt: View {
    let text: String
    let action: String
    let open: () -> Void
    var body: some View {
        VStack(spacing: 12) {
            Text(text).foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action, action: open)
        }.frame(maxWidth: .infinity).frame(height: 200)
    }
}
