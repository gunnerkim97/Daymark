import DaymarkCore
import Foundation

extension Command {
    static var workspaceMap: [Command] {
        let names = WorkReference.Kind.allCases.map(\.rawValue)
        let start: [Field] = [Field("kind", "Type of the starting item.", required: true, options: names), .id]
        return [
            Command("map find", "Look up items across the workspace by title. No bodies, prompts or remote requests.", .read, [
                .query, Field("kind", "Limit the search to one record type.", options: names),
                Field("connected", "Include only items with links.", .boolean)
            ] + Field.paging),
            Command("map around", "List direct neighbors and explain their relationship to a saved record.", .read, start + [
                Field("filter", "Limit neighbors to one record type.", options: names)
            ] + Field.paging),
            Command("map route", "Find a short route between two workspace records through saved links and unambiguous note references.", .read, start + [
                Field("targetKind", "Type of the ending item.", required: true, options: names),
                Field("target", "Ending UUID.", required: true),
                Field("hops", "Maximum links in the answer. Default 8.", .integer, bounds: 1...16),
                Field("through", "Allow only these kinds as intermediate stops.", .array)
            ])
        ]
    }
}

extension DaymarkAPI {
    func workspaceMap(_ name: String, _ p: Parameters) throws -> Object {
        let graph = try WorkspaceGraph(.read(from: db))
        func kind(_ key: String) throws -> WorkReference.Kind {
            guard let type = WorkReference.Kind(rawValue: key) else {
                throw DaymarkError("Use a kind from map find --help.")
            }
            return type
        }
        func vertex(_ item: WorkVertex) -> Object {
            ["kind": item.kind.rawValue, "id": item.id.id.uuidString, "title": item.title, "detail": item.detail,
             "address": item.id.address, "neighbors": graph.degree(of: item.id)]
        }
        func step(_ edge: WorkEdge, _ root: WorkReference) -> Object {
            ["label": edge.label(from: root), "relation": edge.relation.rawValue,
             "direction": edge.from == root ? "outgoing" : "incoming",
             "from": edge.from.address, "to": edge.to.address]
        }
        switch name {
        case "map find":
            let filter = p.has("kind") ? try kind(p.string("kind")) : nil
            let matches = graph.search(p.string("query"), kind: filter, connected: p.flag("connected"))
            return p.page(matches, transform: vertex)
        case "map around", "map route":
            let start = try WorkReference(kind(p.string("kind")), p.id())
            guard let root = graph.vertices[start] else { throw DaymarkError("Starting item unavailable.") }
            if name == "map around" {
                let filter = p.has("filter") ? try kind(p.string("filter")) : nil
                let visible = graph.neighbors(of: start).filter { filter == nil || $0.id.kind == filter }
                var result = p.page(visible) { neighbor -> Object in
                    var row = vertex(neighbor.vertex)
                    row["relationships"] = neighbor.edges.map { step($0, start) }
                    return row
                }
                result["root"] = vertex(root)
                return result
            }
            let end = try WorkReference(kind(p.string("targetKind")), p.id("target"))
            guard graph.vertices[end] != nil else { throw DaymarkError("Destination unavailable.") }
            let through = try p.has("through") ? Set(p.list("through").map(kind)) : nil
            let hops = p.integer("hops", 8)
            guard let route = graph.route(from: start, to: end, hops: hops, using: through) else {
                return ["found": false, "maxHops": hops, "items": [], "steps": []]
            }
            let steps = route.steps.enumerated().map { i, edge in step(edge, route.vertices[i].id) }
            return ["found": true, "maxHops": hops, "items": route.vertices.map(vertex), "steps": steps]
        default: throw DaymarkError("Unknown map command.")
        }
    }
}
