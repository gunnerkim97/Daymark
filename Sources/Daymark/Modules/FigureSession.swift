import SwiftUI
import DaymarkCore

extension FigureFilter {
    var title: String {
        switch self {
        case .all: "All"
        case .pending: "To check"
        case .different: "Different"
        case .unmatched: "Unpaired"
        case .manual: "Manual"
        case .checked: "Checked"
        }
    }
    var color: Color {
        switch self {
        case .all: .ink
        case .pending: .brand
        case .different: .coral
        case .unmatched: .amber
        case .manual: .iris
        case .checked: .good
        }
    }
    var explanation: String {
        switch self {
        case .all: "Every pair and unpaired figure, including previous decisions."
        case .pending: "Figures awaiting a decision, including equal values."
        case .different: "Open pairs with a measured difference in value."
        case .unmatched: "Open quantities on only one side."
        case .manual: "Open pairs with unsupported notation or unclear units."
        case .checked: "Confirmed pairings and notes about intentional differences."
        }
    }
}

extension FigureRow {
    var state: String {
        if checked { return needsNote ? "With note" : "Checked" }
        switch result {
        case .approval: return "Check unit"
        case .different: return "Different"
        case .unitMismatch: return "Other units"
        case .missing: return "Unpaired"
        case .manual: return "Manual"
        case .same: return explicit ? "Equal values" : "Check pair"
        }
    }
    var tint: Color {
        if checked { return needsNote ? .tide : .good }
        switch result {
        case .approval, .manual, .unitMismatch: return .iris
        case .different: return .coral
        case .missing: return .amber
        case .same: return .brand
        }
    }
    var icon: String {
        if checked { return needsNote ? "note.text" : "checkmark.circle" }
        switch result {
        case .approval: return "character.book.closed"
        case .different: return "notequal"
        case .manual, .unitMismatch: return "questionmark.circle"
        case .same: return "equal"
        case .missing: return "link.badge.plus"
        }
    }
    var location: String {
        if let original, let draft { return "Line \(original.line) to line \(draft.line)" }
        if let original { return "Original line \(original.line)" }
        if let draft { return "Draft line \(draft.line)" }
        return ""
    }
}

extension Workspace {
    var figureService: FigureService { FigureService(database: db) }

    func openFigures(_ id: UUID? = nil, filter: FigureFilter = .all) {
        go(.figures, id: id, section: filter == .all ? .main : .figureRows(filter))
    }
    func openFigure(_ row: FigureRow, in value: FigureComparison, filter: FigureFilter = .all) {
        go(.figures, id: value.review.id, section: .figureAt(row.id, value.review.revision, filter))
    }
}

struct FigureShelf: Sendable {
    struct Summary: Identifiable, Sendable {
        let id: UUID
        let title: String
        let revision: UUID
        let counts: FigureCounts
        let queue: [FigureRow]
        let updated: Date
    }
    let items: [Summary]
    let unavailable: [FigureReview]
    var pending: Int { items.reduce(0) { $0 + $1.counts.pending } }

    init(_ records: [FigureReview]) {
        var list = [Summary](), invalid = [FigureReview]()
        for record in records {
            if Task.isCancelled { break }
            if let comparison = try? FigureComparison(record) {
                list.append(.init(id: record.id, title: record.title, revision: record.revision, counts: comparison.counts,
                                  queue: Array(comparison.rows(in: .pending).prefix(3)), updated: record.updated))
            } else { invalid.append(record) }
        }
        items = list.sorted { $0.updated > $1.updated }
        unavailable = invalid
    }
}

@MainActor
final class FigureDesk: ObservableObject {
    enum Form {
        case passages, sample, pair(FigureAddress), correct(FigureAddress), verify(FigureAddress), duplicate, recover, units, guide
    }
    struct Presented: Identifiable {
        let id = UUID()
        let form: Form
        let comparison: FigureComparison?
    }

    /// At most one in-memory comparison per workspace. Navigating away does
    /// not write drafts to disk. Turning the module off erases this buffer.
    @Published private(set) var active: FigureComparison?
    @Published private(set) var base: FigureReview?
    @Published var form: Presented?
    @Published var filter: FigureFilter = .all
    @Published var selected: FigureAddress?
    @Published var notice: String?
    @Published var failure: String?
    @Published var loading = false
    private var job = UUID()

    var dirty: Bool {
        guard let active else { return false }
        return active.review.revision != base?.revision
    }

    func open(_ form: Form, using item: FigureComparison? = nil) {
        self.form = Presented(form: form, comparison: item)
    }

    func clear() {
        job = UUID()
        active = nil
        base = nil
        selected = nil
        filter = .all
        form = nil
        notice = nil
        failure = nil
        loading = false
    }

    /// Called after the user has reviewed an edit. No persistence occurs
    /// until the explicit Save action in the toolbar.
    func apply(_ value: FigureComparison, select key: FigureAddress? = nil, message: String? = nil) {
        if active?.review.id != value.review.id {
            base = nil
            filter = .all
        }
        job = UUID()
        loading = false
        active = value
        notice = message
        selected = key.flatMap { value.row($0) == nil ? nil : $0 }
        if let selected, let row = value.row(selected), !row.included(in: filter) { filter = .all }
        failure = nil
        form = nil
    }

    /// A check may remove the current row from the active filter. Keep
    /// that filter and continue with the next item when possible.
    func record(_ value: FigureComparison, at key: FigureAddress, message: String) {
        let next = value.rows(in: filter)
        var target: FigureAddress? = key
        if !next.contains(where: { $0.id == key }) {
            let before = active?.rows(in: filter).firstIndex { $0.id == key } ?? 0
            target = next.isEmpty ? nil : next[min(before, next.count - 1)].id
        }
        apply(value, select: target, message: message)
    }

    func begin(_ value: FigureComparison, in model: Workspace, message: String? = nil) {
        guard model.enabled(.figures) else { return }
        apply(value, message: message)
        model.openFigures(value.review.id)
    }

    @discardableResult
    func save(in model: Workspace) -> Bool {
        guard model.enabled(.figures), let active else { return false }
        do {
            try model.figureService.save(active, replacing: base)
            base = active.review
            failure = nil
            notice = "Saved privately on this Mac."
            model.reload()
            return true
        } catch {
            failure = error.localizedDescription
            model.reload()
            return false
        }
    }

    func remove(_ snapshot: FigureReview, in model: Workspace) {
        do {
            try model.figureService.remove(snapshot)
            if snapshot.id == active?.review.id { clear() }
            model.reload()
            model.openFigures()
            model.toast("Removed the saved review")
        } catch {
            model.reload()
            model.report(error)
        }
    }

    func canOpen(_ id: UUID?) -> Bool { !dirty || (id != nil && active?.review.id == id) }

    func follow(_ destination: Location, in model: Workspace) async {
        guard destination.page == .figures, model.enabled(.figures) else { return }
        if destination.section == .figureNew {
            guard canOpen(nil) else { return }
            model.location.section = .main
            open(.passages)
            return
        }
        guard let id = destination.id, canOpen(id) else { return }
        let saved = model.item(FigureReview.self, id: id)
        if active?.review.id != id || (!dirty && active?.review.revision != saved?.revision) {
            clear()
            guard let saved else {
                failure = "This comparison is no longer saved."
                return
            }
            loading = true
            let ticket = UUID()
            job = ticket
            let result = await Task.detached(priority: .userInitiated) {
                Result { try FigureComparison(saved) }
            }.value
            guard job == ticket else { return }
            loading = false
            guard !Task.isCancelled, model.enabled(.figures), model.selection == id,
                  model.item(FigureReview.self, id: id)?.revision == saved.revision else { return }
            switch result {
            case .success(let snapshot):
                active = snapshot
                base = saved
            case .failure(let error):
                failure = error.localizedDescription
                return
            }
        }
        guard let active else { return }
        switch destination.section {
        case .figureRows(let filter):
            self.filter = filter
            selected = nil
        case .figureAt(let key, let version, let filter):
            guard active.review.revision == version, let row = active.row(key), row.included(in: filter) else {
                self.filter = .all
                selected = nil
                notice = "This review has changed. Choose a current figure."
                return
            }
            self.filter = filter
            selected = key
        default:
            filter = .all
            selected = nil
        }
    }
}
