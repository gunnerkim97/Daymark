import DaymarkCore
import SwiftUI

/// The dashboard, drag surface and inert size preview use the same view tree.
struct WidgetBody: View {
    @EnvironmentObject private var model: Workspace
    let item: BoardItem
    let style: DashboardStyle
    let size: WidgetSize

    var body: some View {
        Group {
            if size == .glance {
                WidgetGlance(item: item, style: style)
            } else if item.isPin && item.title(in: model) == nil {
                BoardContent(item: item).frame(maxHeight: .infinity)
            } else if size.rows == 4 {
                VStack(spacing: 0) {
                    BoardContent(item: item, previewStyle: style)
                        .frame(maxWidth: .infinity).frame(height: 200, alignment: .top)
                    if let other = model.prefs.styles(item).first(where: { $0 != style }) {
                        WidgetSection(title: other.title(for: item.module), symbol: other.symbol(for: item.module),
                                      color: item.color) { other.open(item.module, in: model) }
                        other.content(for: item.module)
                            .frame(maxWidth: .infinity).frame(height: 200, alignment: .top)
                    } else {
                        WidgetSection(title: item.detailTitle, symbol: item.detailSymbol, color: item.color) {
                            item.open(in: model)
                        }
                        WidgetDetail(item: item)
                    }
                }
            } else {
                BoardContent(item: item, previewStyle: style)
            }
        }.frame(maxWidth: .infinity).frame(height: size.bodyHeight, alignment: .top)
    }
}

struct WidgetSection: View {
    let title: String
    let symbol: String
    let color: Color
    let action: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            Divider().padding(.vertical, 25)
            Button(action: action) {
                HStack(spacing: 8) {
                    Image(systemName: symbol).foregroundStyle(color).font(.system(size: 15, weight: .medium))
                        .frame(width: 19, height: 21)
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.mutedInk)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open \(title)")
            Spacer(minLength: 0)
        }.frame(height: 87)
    }
}

extension BoardItem {
    func symbol(for style: DashboardStyle) -> String { isPin ? symbol : style.symbol(for: module) }
}

extension DashboardStyle {
    func cardTitle(for module: ModuleID, size: WidgetSize) -> String {
        if self == .month && size == .glance { return "This week" }
        return title(for: module)
    }
    func symbol(for module: ModuleID) -> String {
        switch self {
        case .standard: return module.symbol
        case .progress: return "rectangle.split.3x1"
        case .month: return "calendar"
        case .usage: return "chart.bar"
        case .decisions: return "checkmark.seal"
        case .reading: return "book"
        case .estimates: return "clock.badge.checkmark"
        case .sessionNotes: return "bookmark"
        case .habitHistory: return "calendar"
        case .measures: return "chart.bar"
        case .openings: return "clock"
        case .milestones: return "diamond"
        case .highlights: return "highlighter"
        case .workshopResults: return "checklist"
        case .claimOwners: return "person.2"
        case .memoryHistory: return "rectangle.stack"
        case .updateReplies: return "bubble.left"
        case .beforeWeek: return "calendar"
        case .waitReports: return "tray.and.arrow.down"
        case .trialResults: return "chart.bar"
        case .daysPins: return "pin"
        case .planBList: return "calendar.badge.clock"
        case .returnQueue: return "calendar"
        case .dispatchTrips: return "list.bullet.rectangle"
        case .figureQueue: return "text.magnifyingglass"
        case .briefChecks: return "checkmark.seal"
        case .paperReceipts: return "checkmark.rectangle.stack"
        case .watchTasks: return "checklist"
        }
    }
}

struct WidgetActions: View {
    @EnvironmentObject private var model: Workspace
    let item: BoardItem
    let edit: () -> Void

    var body: some View {
        Button("Preview sizes…", systemImage: "rectangle.stack", action: edit)
        Menu("Size") {
            Picker("Size", selection: Binding(get: { model.prefs.size(item) }, set: { model.resizeWidget(item, to: $0) })) {
                ForEach(model.prefs.sizes(item)) { choice in Text(choice.title).tag(choice) }
            }.pickerStyle(.inline).labelsHidden()
        }
        if model.prefs.hasCompanion(item), model.prefs.styles(item).count > 1 {
            Menu("Combine both views") {
                Button("Tall") { model.combineWidgets(item.module, as: .tall) }
                Button("Large") { model.combineWidgets(item.module, as: .large) }
            }
        }
        if item.isCompanion {
            Button("Remove second widget", systemImage: "minus.circle") { model.changeCompanion(item.module, add: false) }
        } else if let label = model.prefs.companionAction(item) {
            Button(label, systemImage: "plus.square.on.square") { model.changeCompanion(item.module, add: true) }
        }
    }
}

extension Preferences {
    func companionAction(_ item: BoardItem) -> String? {
        guard item.isMain, !hasCompanion(item), let other = styles(item).first(where: { $0 != style(item) }) else { return nil }
        if size(item).rows == 4 { return "Split into two widgets" }
        return "Add \(other.choice(for: item.module)) widget"
    }
}
