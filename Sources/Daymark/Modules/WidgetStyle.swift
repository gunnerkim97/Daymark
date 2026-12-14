import DaymarkCore
import SwiftUI

/// Style keys are stable across saved layouts. Unrecognized values are left
/// alone so older clients can still display and rearrange the rest of a board.
enum DashboardStyle: String, Sendable, Identifiable {
    case standard, progress, month, usage, decisions, reading, estimates

    var id: String { rawValue }

    func title(for module: ModuleID) -> String {
        switch self {
        case .standard: return module.widgetTitle
        case .progress: return "Task board"
        case .month: return "Month"
        case .usage: return "Model usage"
        case .decisions: return "Decisions"
        case .reading: return "Reading list"
        case .estimates: return "Estimates"
        }
    }

    func choice(for module: ModuleID) -> String {
        if self == .standard && module == .agents { return "Live runs" }
        if self == .standard && module == .routines { return "Schedules" }
        return title(for: module)
    }

    func explanation(for module: ModuleID) -> String {
        switch self {
        case .standard:
            switch module {
            case .tasks: return "See today’s plan, check off tasks and add to your day."
            case .planner: return "Scan today’s time blocks and see what comes next."
            case .agents: return "Follow active runs and see which agents need you."
            case .library: return "Continue a recent note and follow its links."
            case .routines: return "See scheduled checks and follow up on any failures."
            case .review: return "See your activity each day and open that day’s review."
            default: return module.explanation
            }
        case .progress: return "Pick a stage to see its open tasks and total estimated time."
        case .month: return "Choose a day to open its plan. Underlines mark scheduled work."
        case .usage: return "Compare reported tokens by model and inspect the runs behind each total."
        case .decisions: return "Follow the latest choice for each topic or focus on reviews that are due."
        case .reading: return "Catch up on unread headlines and starred repositories from saved digests."
        case .estimates: return "Compare estimates with logged time for tasks finished in the last 7 days."
        }
    }

    @MainActor @ViewBuilder
    func content(for module: ModuleID) -> some View {
        switch self {
        case .standard: module.widget
        case .progress: TaskProgressWidget()
        case .month: PlannerMonthWidget()
        case .usage: AgentUsageWidget()
        case .decisions: DecisionWidget()
        case .reading: ReadingWidget()
        case .estimates: EstimateWidget()
        }
    }

    @MainActor
    func open(_ module: ModuleID, in model: Workspace) {
        switch self {
        case .progress: model.go(.tasks, section: .progressBoard)
        case .usage: model.go(.agents, section: .agentUsageModel(nil))
        case .decisions: model.openDecisions()
        case .reading: model.go(.routines, section: .readingQueue)
        case .estimates: model.go(.review, section: .reviewTime)
        case .standard, .month: model.go(module, date: [.tasks, .planner].contains(module) ? model.now : nil)
        }
    }
}

extension BoardItem {
    var styles: [DashboardStyle] {
        guard !isPin else { return [.standard] }
        switch module {
        case .tasks: return [.standard, .progress]
        case .planner: return [.standard, .month]
        case .agents: return [.standard, .usage]
        case .library: return [.standard, .decisions]
        case .routines: return [.standard, .reading]
        case .review: return [.standard, .estimates]
        default: return [.standard]
        }
    }
}

extension Preferences {
    func styles(_ item: BoardItem) -> [DashboardStyle] {
        if disabled.contains(item.module) || (item.module == .routines && disabled.contains(.library))
            || (item.module == .review && !disabled.isDisjoint(with: [.tasks, .focus])) {
            return [.standard]
        }
        return item.styles
    }

    func style(_ item: BoardItem) -> DashboardStyle {
        guard !item.isPin, let value = widgetStyles?[item.module.rawValue],
              let style = DashboardStyle(rawValue: value), styles(item).contains(style) else { return .standard }
        return style
    }

    mutating func setStyle(_ style: DashboardStyle, for item: BoardItem) {
        guard item.styles.count > 1, item.styles.contains(style) else { return }
        var values = widgetStyles ?? [:]
        values[item.module.rawValue] = style == .standard ? nil : style.rawValue
        widgetStyles = values.isEmpty ? nil : values
    }
}

/// A preview owns a draft. Applying the draft changes just this widget and
/// fails if the live widget changed while the editor was open.
struct WidgetAppearance: Equatable {
    let item: BoardItem
    var style: DashboardStyle
    var wide: Bool
    var visible: Bool

    init(_ item: BoardItem, in prefs: Preferences) {
        self.item = item
        style = prefs.style(item)
        wide = prefs.wide(item)
        visible = prefs.shown(item)
    }

    func applying(to prefs: Preferences) -> Preferences {
        var updated = prefs
        if prefs.style(item) != style { updated.setStyle(style, for: item) }
        if updated.wide(item) != wide { updated.widthToggle(item) }
        updated.show(item, visible: visible)
        return updated
    }
}

extension Workspace {
    func changeWidget(_ original: WidgetAppearance, to draft: WidgetAppearance) throws {
        guard original != draft else { return }
        try saveAppearance(draft, replacing: original)
        toast("Updated the \(draft.item.module.title) widget") { [weak self] in
            guard let self else { return }
            do { try self.saveAppearance(original, replacing: draft) }
            catch { self.toast(error.localizedDescription) }
        }
    }

    /// The editor and Undo operate on one widget. Read the current settings
    /// in the transaction so unrelated changes survive a second writer.
    private func saveAppearance(_ next: WidgetAppearance, replacing previous: WidgetAppearance) throws {
        defer { reload() }
        try db.transaction {
            let item = next.item
            let current = try db.get(Preferences.self, id: prefs.id) ?? prefs
            guard item == previous.item, current.styles(item).count > 1, current.styles(item).contains(next.style),
                  WidgetAppearance(item, in: current) == previous else {
                throw DaymarkError("This widget has changed. Reopen the editor to see the latest version.")
            }
            try db.save(next.applying(to: current))
        }
    }
}

/// Inputs are immutable snapshots. Recompute when the relevant records, clock
/// boundary or Calendar overlay changes, avoiding a sort on each resize.
struct WidgetProjection<Key: Equatable, Value: Sendable, Content: View>: View {
    let key: Key
    let compute: @Sendable () -> Value
    @ViewBuilder var content: (Value) -> Content
    @State private var cached: (Key, Value)?

    var body: some View {
        Group {
            if let cached, cached.0 == key { content(cached.1) }
            else { ProgressView().controlSize(.small).accessibilityLabel("Updating widget").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: key) {
            if let cached, cached.0 == key { return }
            let job = Task.detached(priority: .userInitiated, operation: compute)
            let value = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            if !Task.isCancelled { cached = (key, value) }
        }
    }
}
