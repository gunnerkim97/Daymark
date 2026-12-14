import Foundation

extension CanvasBoard {
    /// Place a new card close to a requested point. Search in expanding rings
    /// and prefer a free place to the right of a selected card.
    public func freePoint(near requested: Point = .origin) -> Point {
        func fits(_ point: Point) -> Bool {
            !cards.contains { card in
                abs(card.position.x - point.x) < Self.width + 20 && abs(card.position.y - point.y) < Self.height + 20
            }
        }
        let center = requested.shifted(0, 0)
        if fits(center) { return center }
        for ring in 1...20 {
            for distance in 0...ring {
                for sign in [1,-1] {
                    let d = distance * sign
                    for (dx, dy) in [(ring, d), (d, ring), (-ring, d), (d, -ring)] {
                        let point = center.shifted(320 * dx, 192 * dy)
                        if fits(point) { return point }
                    }
                }
            }
        }
        return center
    }

    /// Use arrows as reading order. Levels wrap so a long chain stays
    /// navigable. Pure cycles have no natural first card, so the oldest
    /// remaining card anchors each loop. Ties keep the saved card order.
    public func arranged() -> Self {
        guard !cards.isEmpty else { return self }
        var result = self
        let targets = Dictionary(grouping: arrows, by: \.from).mapValues { $0.map(\.to) }
        var incoming = Dictionary(grouping: arrows, by: \.to).mapValues(\.count)
        var pending = Set(cards.map(\.id))
        let width = max(2, Int(ceil(sqrt(Double(cards.count) * 1.4))))
        var order = [[Int]]()
        while !pending.isEmpty {
            var current = cards.indices.filter { pending.contains(cards[$0].id) && incoming[cards[$0].id, default: 0] == 0 }
            if current.isEmpty, let i = cards.indices.first(where: { pending.contains(cards[$0].id) }) { current = [i] }
            guard !current.isEmpty else { break }
            order.append(current)
            for i in current {
                let id = cards[i].id
                pending.remove(id)
                for target in targets[id] ?? [] { incoming[target, default: 0] -= 1 }
            }
        }
        // A grid for loose collections. A shared direction for diagrams.
        if order.count > max(5, width + 2) || order.contains(where: { $0.count > 6 }) || arrows.isEmpty {
            for (position, index) in order.flatMap({ $0 }).enumerated() {
                result.cards[index].position = Point(position % width * 320, position / width * 192)
            }
        } else {
            for (column, group) in order.enumerated() {
                for (index, slot) in group.enumerated() {
                    result.cards[slot].position = Point(328 * column, 192 * index - 96 * (group.count - 1))
                }
            }
        }
        return result
    }
}

/// A deliberate starting snapshot of one project's open work and directly
/// associated sources. The suggested arrows belong to this board. They never
/// affect deadlines, task prerequisites or Library backlinks.
public struct CanvasProjectDraft: Sendable {
    public let project: Project
    public let tasks: [WorkItem]
    public let total: Int
    public let sources: [UUID: WorkReference]
    public let titles: [WorkReference: String]

    public init(project: Project, work: [WorkItem], notes: [Note], questions: [ResearchQuestion]) {
        let candidates = work.filter { $0.projectID == project.id && !$0.isDone }.sorted(by: WorkItem.plannedOrder)
        let tasks = Array(candidates.prefix(6))
        let ids = Set(tasks.map(\.id))
        var sources: [UUID: WorkReference] = [:]
        var titles: [WorkReference: String] = [:]
        for question in questions {
            guard let id = question.taskID, ids.contains(id), sources[id] == nil else { continue }
            let ref = WorkReference(.question, question.id)
            sources[id] = ref
            titles[ref] = question.title
        }
        for note in notes {
            guard let id = note.taskID, ids.contains(id), sources[id] == nil else { continue }
            let ref = WorkReference(.note, note.id)
            sources[id] = ref
            titles[ref] = note.title
        }
        self.project = project
        self.tasks = tasks
        self.sources = sources
        self.titles = titles
        total = candidates.count
    }

    public func make(title: String) -> CanvasBoard {
        let home = CanvasBoard.Card(reference: WorkReference(.project, project.id), at: .origin)
        var board = CanvasBoard(title: title, cards: [home])
        for (index, task) in tasks.enumerated() {
            let row = index * 192 - 96 * (tasks.count - 1)
            let card = CanvasBoard.Card(reference: WorkReference(.task, task.id), at: .init(328, row))
            board.cards.append(card)
            board.arrows.append(.init(from: home.id, to: card.id))
            if let reference = sources[task.id] {
                let detail = CanvasBoard.Card(reference: reference, at: .init(656, row))
                board.cards.append(detail)
                board.arrows.append(.init(from: card.id, to: detail.id,
                                          label: reference.kind == .question ? "Explore" : "Read"))
            }
        }
        return board
    }
}
