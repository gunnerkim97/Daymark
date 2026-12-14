import SwiftUI
import DaymarkCore

extension CanvasBoard.Ink {
    var color: Color {
        switch self {
        case .honey: return .amber
        case .mint: return .good
        case .sky: return .tide
        case .rose: return .coral
        case .violet: return .iris
        }
    }
    var paper: Color {
        switch self {
        case .honey: return .adaptive(0xFFF1BF, 0x453822)
        case .mint: return .adaptive(0xD9F4E7, 0x203D32)
        case .sky: return .adaptive(0xD7F4F8, 0x1C3740)
        case .rose: return .adaptive(0xFCE1DE, 0x452A31)
        case .violet: return .adaptive(0xEEE5FD, 0x342B4B)
        }
    }
}

extension Workspace {
    func preferredCanvas(_ boards: [CanvasBoard]) -> CanvasBoard? {
        if let id = prefs.canvasBoardID, let pinned = boards.first(where: { $0.id == id }) { return pinned }
        return boards.first
    }

    func useCanvasWidget(_ board: CanvasBoard) {
        guard enabled(.canvas), item(CanvasBoard.self, id: board.id) != nil else { return }
        let previous = prefs.canvasBoardID
        prefs.canvasBoardID = board.id
        toast("Canvas selected for Dashboard") { [weak self] in
            guard let self, self.prefs.canvasBoardID == board.id else { return }
            self.prefs.canvasBoardID = previous
        }
    }

    @discardableResult
    func changeCanvas(_ next: CanvasBoard?, replacing old: CanvasBoard?, message: String) -> Bool {
        guard enabled(.canvas) else { return false }
        if old == next { return true }
        do {
            let change = try CanvasService(database: db).commit(next, replacing: old)
            reload()
            toast(message) { [weak self] in
                guard let self else { return }
                _ = self.write { try CanvasService(database: $0).undo(change) }
            }
            return true
        } catch {
            reload()
            report(error)
            return false
        }
    }

    func openCanvasRecord(_ ref: WorkReference) {
        guard enabled(.canvas), enabled(ref.kind.module), CanvasBoard.available.contains(ref.kind) else { return }
        do { try open(ref.link) } catch { report(error) }
    }
}

struct CanvasCardData: Identifiable {
    let card: CanvasBoard.Card
    let record: CanvasRecord?
    let disabled: Bool
    var id: UUID { card.id }
    var unavailable: Bool { card.reference != nil && record == nil }
    var kind: String { card.reference?.kind.label ?? "Sticky note" }
    var symbol: String {
        if disabled { return "eye.slash" }
        if unavailable { return "questionmark.square.dashed" }
        if record?.completed == true { return "checkmark.circle.fill" }
        return card.reference?.kind.symbol ?? "note.text"
    }
    var color: Color {
        if unavailable { return .mutedInk }
        if record?.completed == true { return .good }
        return card.reference?.kind.tint ?? card.ink.color
    }
    var title: String {
        if let record { return record.title }
        if let kind = card.reference?.kind {
            return disabled ? "\(kind.module.title) is off" : "\(kind.label) unavailable"
        }
        return card.text
    }
}

/// Lookup work happens once per source change. No title from a disabled
/// module survives in the page while the next projection is being prepared.
struct CanvasSourceView<Content: View>: View {
    let board: CanvasBoard
    @EnvironmentObject private var model: Workspace
    @ViewBuilder let content: ([CanvasCardData]) -> Content
    @State private var loaded: (Input, CanvasCatalog)?
    private struct Input: Equatable {
        let targets: Set<WorkReference>
        let tasks, projects, notes, questions: UUID?
    }

    var body: some View {
        let targets = Set(board.cards.compactMap(\.reference))
        let kinds = Set(targets.map(\.kind))
        func active(_ kind: WorkReference.Kind) -> Bool {
            kinds.contains(kind) && model.enabled(kind.module)
        }
        let input = Input(targets: targets,
                          tasks: active(.task) ? model.stamp(WorkItem.self) : nil,
                          projects: active(.project) ? model.stamp(Project.self) : nil,
                          notes: active(.note) ? model.stamp(Note.self) : nil,
                          questions: active(.question) ? model.stamp(ResearchQuestion.self) : nil)
        return Group {
            if let (key, catalog) = loaded, key == input || key.targets == input.targets {
                content(board.cards.map { card in
                    let disabled = card.reference.map { !model.enabled($0.kind.module) } ?? false
                    let record = disabled ? nil : card.reference.flatMap { catalog.records[$0] }
                    return CanvasCardData(card: card, record: record, disabled: disabled)
                }).disabled(key != input)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: input) {
            guard loaded?.0 != input else { return }
            let cards = board.cards
            let work = input.tasks == nil ? [] : model.tasks
            let projects = input.projects == nil ? [] : model.projects
            let notes = input.notes == nil ? [] : model.items(Note.self)
            let questions = input.questions == nil ? [] : model.items(ResearchQuestion.self)
            let next = await Task.detached(priority: .userInitiated) {
                CanvasCatalog(cards: cards, tasks: work, projects: projects, notes: notes, questions: questions)
            }.value
            if !Task.isCancelled { loaded = (input, next) }
        }
    }
}
