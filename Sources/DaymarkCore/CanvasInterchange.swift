import Foundation

/// Read and write a bounded subset of JSON Canvas 1.0. Identifiers in the
/// interchange file are local to that file. This path never resolves a
/// filesystem reference, opens a URL, or associates a UUID with local work.
public enum CanvasInterchange {
    public static let maxBytes = 2_097_152

    public struct Review: Sendable {
        public let board: CanvasBoard
        public let externalCards: Int
        public let groups: Int
        public let simplifiedArrows: Int
        public let repositioned: Bool
    }

    private struct Document: Codable {
        let nodes: [Node]
        let edges: [Edge]?
    }
    private struct Node: Codable {
        let id: String
        let type: String
        let x, y, width, height: Int
        var color: String?
        var text, file, url, label: String?
    }
    private struct Edge: Codable {
        let id, fromNode, toNode: String
        var label, fromEnd, toEnd: String?
    }

    /// A caller must explicitly supply every title it intends to disclose.
    /// The default snapshot represents linked records by type alone.
    public static func snapshot(_ board: CanvasBoard, titles: [WorkReference: String] = [:]) throws -> Data {
        try board.validate()
        var ids: [UUID: String] = [:]
        var nodes: [Node] = []
        for (index, card) in board.cards.enumerated() {
            let id = "card-\(index + 1)"
            ids[card.id] = id
            let body: String
            let color: String?
            if let ref = card.reference {
                let type = switch ref.kind {
                case .note: "Note"
                case .task: "Task"
                case .project: "Project"
                case .question: "Research question"
                default: "Record"
                }
                let title = titles[ref]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                body = title.isEmpty ? type : String(title.prefix(300))
                color = nil
            } else {
                body = card.text
                color = preset(card.ink)
            }
            guard body.utf8.count <= 4096, !body.contains("\0") else {
                throw DaymarkError("A linked title is too large to share. Leave titles off and try again.")
            }
            nodes.append(Node(id: id, type: "text", x: card.position.x - CanvasBoard.width / 2,
                              y: card.position.y - CanvasBoard.height / 2, width: CanvasBoard.width,
                              height: CanvasBoard.height, color: color, text: body))
        }
        let edges = try board.arrows.enumerated().map { index, arrow in
            guard let from = ids[arrow.from], let to = ids[arrow.to] else {
                throw DaymarkError("An arrow is missing a card.")
            }
            return Edge(id: "line-\(index + 1)", fromNode: from, toNode: to,
                        label: arrow.label.isEmpty ? nil : arrow.label, fromEnd: "none", toEnd: "arrow")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(Document(nodes: nodes, edges: edges))
        guard data.count <= maxBytes else { throw tooLarge }
        return data
    }

    public static func export(_ board: CanvasBoard, titles: [WorkReference: String] = [:],
                              to file: URL, separateFrom workspace: URL) throws {
        try BackupFiles.checkLocation(file, separateFrom: workspace)
        let data = try snapshot(board, titles: titles)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public static func read(_ file: URL) throws -> Review {
        guard file.isFileURL else { throw DaymarkError("Choose a local .canvas file.") }
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else {
            throw DaymarkError("Choose a regular .canvas file.")
        }
        guard let size = info.fileSize, size <= maxBytes else { throw tooLarge }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maxBytes + 1) ?? Data()
        guard size == data.count else { throw DaymarkError("This file changed. Choose it again.") }
        let title = file.deletingPathExtension().lastPathComponent
            .components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return try review(data, named: title.isEmpty ? "Imported canvas" : String(title.prefix(100)))
    }

    public static func review(_ data: Data, named title: String) throws -> Review {
        guard data.count <= maxBytes else { throw tooLarge }
        guard let file = try? JSONDecoder().decode(Document.self, from: data) else {
            throw DaymarkError("Choose a JSON Canvas file with valid nodes and edges.")
        }
        let edges = file.edges ?? []
        guard !file.nodes.isEmpty, file.nodes.count <= CanvasBoard.maxCards,
              edges.count <= CanvasBoard.maxArrows else {
            throw DaymarkError("Choose a canvas with 1 to \(CanvasBoard.maxCards) cards and up to \(CanvasBoard.maxArrows) arrows.")
        }
        typealias Point = CanvasBoard.Point
        let centers: [Point] = try file.nodes.map { node in
            let range = -1_000_000_000...1_000_000_000
            guard range.contains(node.x), range.contains(node.y),
                  (1...1_000_000_000).contains(node.width), (1...1_000_000_000).contains(node.height) else {
                throw DaymarkError("Check the position and size of each JSON Canvas node.")
            }
            return Point(node.x + node.width / 2, node.y + node.height / 2)
        }
        let adjust = centers.contains { !$0.valid }
        let xs = centers.map(\.x), ys = centers.map(\.y)
        let x0 = xs.min() ?? 0, y0 = ys.min() ?? 0
        let width = (xs.max() ?? 0) - x0, height = (ys.max() ?? 0) - y0
        let ratio = min(1, Double(CanvasBoard.limit * 2) / Double(max(1, width, height)))
        func place(_ point: Point) -> Point {
            guard adjust else { return point }
            func scaled(_ value: Int, _ extent: Int) -> Int {
                Int(((Double(value) - Double(extent) / 2) * ratio).rounded())
            }
            return Point(scaled(point.x - x0, width), scaled(point.y - y0, height))
        }

        var board = CanvasBoard(title: title)
        var ids: [String: UUID] = [:], lines: Set<String> = []
        var external = 0, groups = 0, simplified = 0
        for (node, center) in zip(file.nodes, centers) {
            guard !node.id.isEmpty, node.id.utf8.count <= 512, ids[node.id] == nil else {
                throw DaymarkError("Each JSON Canvas card needs a unique ID.")
            }
            let body: String?
            switch node.type {
            case "text": body = node.text
            case "file": body = node.file; external += 1
            case "link": body = node.url; external += 1
            case "group":
                body = node.label?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? node.label : "Group"
                groups += 1
            default: throw DaymarkError("Choose a canvas containing text, file, link or group nodes.")
            }
            guard let body else { throw DaymarkError("A JSON Canvas card is missing text.") }
            let card = CanvasBoard.Card(sticky: body, ink: ink(node.color), at: place(center))
            ids[node.id] = card.id
            board.cards.append(card)
        }
        for edge in edges {
            guard !edge.id.isEmpty, edge.id.utf8.count <= 512, lines.insert(edge.id).inserted,
                  let a = ids[edge.fromNode], let b = ids[edge.toNode] else {
                throw DaymarkError("Each arrow needs a unique ID and two cards in this file.")
            }
            let start = edge.fromEnd ?? "none", end = edge.toEnd ?? "arrow"
            guard ["arrow", "none"].contains(start), ["arrow", "none"].contains(end) else {
                throw DaymarkError("Check the arrow ends in this JSON Canvas file.")
            }
            if start == end { simplified += 1 }
            let reverse = start == "arrow" && end == "none"
            board.arrows.append(.init(from: reverse ? b : a, to: reverse ? a : b, label: edge.label ?? ""))
        }
        try board.validate()
        return Review(board: board, externalCards: external, groups: groups,
                      simplifiedArrows: simplified, repositioned: adjust)
    }

    private static var tooLarge: DaymarkError { DaymarkError("Choose a canvas up to 2 MB.") }
    private static func preset(_ ink: CanvasBoard.Ink) -> String {
        switch ink {
        case .rose: "1"
        case .honey: "3"
        case .mint: "4"
        case .sky: "5"
        case .violet: "6"
        }
    }
    private static func ink(_ preset: String?) -> CanvasBoard.Ink {
        switch preset {
        case "1": .rose
        case "4": .mint
        case "5": .sky
        case "6": .violet
        default: .honey
        }
    }
}
