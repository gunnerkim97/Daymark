#if DEBUG
import DaymarkCore
import SwiftUI

extension RenderFixtures {
    /// Apply only to a disposable preview workspace, after the other fixtures.
    static func widgetSizes(_ name: String, model: Workspace) throws {
        guard model.isPreview else { throw DaymarkError("Widget sizes require a preview database.") }
        var layout = model.prefs
        if let size = WidgetSize(rawValue: name) {
            for item in layout.board where layout.sizes(item).contains(size) {
                layout.setSize(size, for: item)
                layout.show(item, visible: true)
            }
        } else if name == "split" {
            for module in ModuleID.features where BoardItem(module).styles.count > 1 {
                layout.setCompanion(for: module, visible: true)
                layout.setSize(.glance, for: BoardItem(module))
                layout.setSize(.standard, for: BoardItem(companionFor: module))
            }
        } else if name == "mixed" {
            let starter = DashboardLayout(name: "Size preview",
                                          widgets: [.tasks, .planner, .focus, .review, .habits, .agents, .library,
                                                    .research, .routines, .forecast, .goals, .projects, .people],
                                          wide: [], sizes: [.tasks: .tall, .focus: .glance, .habits: .glance, .agents: .glance,
                                                            .library: .glance, .research: .glance, .routines: .glance,
                                                            .forecast: .glance, .goals: .glance, .projects: .glance, .people: .glance])
            layout = starter.applying(to: layout)
        } else if name == "detail" || name == "detailGlance" || name == "detailStyles" || name == "detailWide" {
            let modules: [ModuleID] = [.habits, .focus, .forecast, .projects, .goals, .research]
            layout = DashboardLayout(name: "Details", widgets: modules, wide: []).applying(to: layout)
            for module in modules {
                let item = BoardItem(module)
                if name != "detail", let secondary = item.styles.last { layout.setStyle(secondary, for: item) }
                if name == "detail" { layout.setSize(.tall, for: item) }
                if name == "detailGlance" { layout.setSize(.glance, for: item) }
                if name == "detailWide" { layout.setSize(.wide, for: item) }
            }
        } else if let starter = DashboardLayout.starters.first(where: { $0.name == name }) {
            layout = starter.applying(to: layout)
        } else {
            throw DaymarkError("Unknown widget size preview")
        }
        model.prefs = layout
    }
}
#endif
