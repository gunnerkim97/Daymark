import SwiftUI
import DaymarkCore

/// The normal card has no target. A targeted card follows a live record by
/// identity. It never snapshots a title, note excerpt or private task contents.
struct BoardItem: Identifiable, Equatable, Hashable, Codable, Sendable {
    let module: ModuleID
    let target: UUID?
    private enum TargetType: String, Codable, Sendable { case singleTask }
    private let type: TargetType?
    private let companion: Bool?
    var isCompanion: Bool { target == nil && companion == true }
    var isMain: Bool { !isPin && !isCompanion }
    var singleTask: Bool { module == .tasks && type == .singleTask }
    init(taskID: UUID) {
        module = .tasks
        target = taskID
        type = .singleTask
        companion = nil
    }
    init(_ module: ModuleID, _ target: UUID? = nil) {
        self.module = module
        self.target = target
        type = nil
        companion = nil
    }
    init(companionFor module: ModuleID) {
        self.module = module
        target = nil
        type = nil
        companion = true
    }
    var id: String {
        if isCompanion { return module.rawValue + "-companion" }
        return target.map { module.rawValue + (singleTask ? "-task-" : "-") + $0.uuidString } ?? module.rawValue
    }
    var isPin: Bool { target != nil }
    var symbol: String {
        guard isPin else { return module.symbol }
        switch module {
        case .tasks: return singleTask ? "checkmark.circle" : "line.3.horizontal.decrease.circle"
        case .projects: return "folder.fill"
        case .library: return "doc.text"
        case .research: return "text.quote"
        default: return module.symbol
        }
    }
    var color: Color { module.color }
    static let supported: [ModuleID] = [.tasks, .projects, .library, .research]
    var noun: String {
        switch module {
        case .tasks: return singleTask ? "Task" : "Task view"
        case .projects: return "Project"
        case .library: return "Note"
        case .research: return "Question"
        default: return module.title
        }
    }

    @MainActor func title(in model: Workspace) -> String? {
        guard let target else {
            return model.prefs.style(self).cardTitle(for: module, size: model.prefs.size(self))
        }
        guard model.enabled(module) else { return nil }
        switch module {
        case .tasks: return singleTask ? model.dependencies.items[target]?.title : model.taskView(id: target)?.name
        case .projects: return model.projects.first { $0.id == target && !$0.archived }?.name
        case .library: return model.item(Note.self, id: target)?.title
        case .research: return model.item(ResearchQuestion.self, id: target)?.title
        default: return nil
        }
    }

    @MainActor func open(in model: Workspace) {
        guard let target else {
            model.prefs.style(self).open(module, in: model)
            return
        }
        guard title(in: model) != nil else { model.toast("This \(noun.lowercased()) is unavailable"); return }
        if singleTask { model.openTaskMap(target) }
        else { model.go(module, id: target) }
    }
}

struct WidgetPin: Codable, Equatable, Sendable {
    let item: BoardItem
    var position: Int
    var wide = false
    var hidden = false
}

extension Preferences {
    /// Use the same migration on reload and when comparing a stored layout
    /// in a transaction. New modules start in the chooser, off the board.
    mutating func includeNewWidgets() {
        var seen = Set<ModuleID>()
        hiddenWidgets.formUnion(Set(ModuleID.features).subtracting(order))
        order = (order + ModuleID.features).filter { $0.optional && seen.insert($0).inserted }
    }

    var board: [BoardItem] {
        var seen = Set<BoardItem>()
        var items = (order + ModuleID.features).filter(\.optional).map { BoardItem($0) }.filter { seen.insert($0).inserted }
        for pin in (pins ?? []).sorted(by: { $0.position < $1.position }) {
            let valid = pin.item.isCompanion ? pin.item.styles.count > 1 :
                pin.item.isPin && BoardItem.supported.contains(pin.item.module)
            guard valid, seen.insert(pin.item).inserted else { continue }
            items.insert(pin.item, at: max(0, min(items.count, pin.position)))
        }
        return items
    }
    var visibleBoard: [BoardItem] {
        board.filter { available($0) && shown($0) }
    }
    func wide(_ item: BoardItem) -> Bool {
        if item.isMain { return wideWidgets.contains(item.module) }
        return pins?.first(where: { $0.item == item })?.wide == true
    }
    func shown(_ item: BoardItem) -> Bool {
        if item.isMain { return !hiddenWidgets.contains(item.module) }
        return pins?.first(where: { $0.item == item })?.hidden == false
    }
    mutating func widthToggle(_ item: BoardItem) {
        setSize(size(item).togglingWidth, for: item)
    }
    mutating func show(_ item: BoardItem, visible: Bool) {
        if item.isMain {
            if visible { hiddenWidgets.remove(item.module) }
            else { hiddenWidgets.insert(item.module) }
        } else if let index = pins?.firstIndex(where: { $0.item == item }) {
            pins?[index].hidden = !visible
        }
    }
    mutating func arrange(_ items: [BoardItem]) {
        order = items.filter(\.isMain).map(\.module)
        let old = pins ?? []
        let personal: [WidgetPin] = items.enumerated().compactMap { index, item in
            guard !item.isMain else { return nil }
            var pin = old.first(where: { $0.item == item }) ?? WidgetPin(item: item, position: index)
            pin.position = index
            return pin
        }
        pins = personal.isEmpty ? nil : personal
    }
    mutating func reposition(_ source: BoardItem, at destination: BoardItem) {
        var items = board
        guard source != destination, let a = items.firstIndex(of: source),
              let b = items.firstIndex(of: destination) else { return }
        items.remove(at: a)
        items.insert(source, at: b)
        // The chooser changes the reading order for every window width.
        // Explicit coordinates would otherwise mask that change.
        widgetPositions = nil
        arrange(items)
    }
    mutating func pin(_ item: BoardItem) {
        guard item.isPin, BoardItem.supported.contains(item.module) else { return }
        var current = board.filter { $0 != item }
        current.insert(item, at: 0)
        arrange(current)
        show(item, visible: true)
    }
    mutating func unpin(_ item: BoardItem) {
        guard item.isPin else { return }
        clearWidgetSettings(for: item)
        arrange(board.filter { $0 != item })
    }
}
