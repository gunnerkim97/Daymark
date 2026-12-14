import Foundation

enum ChangeFilter: String, CaseIterable, Identifiable {
    case changes = "Changes"
    case revised = "Revised"
    case added = "Later only"
    case absent = "Earlier only"
    case same = "Unchanged"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .changes: "arrow.left.arrow.right"
        case .revised: "pencil.circle"
        case .added: "plus.circle"
        case .absent: "minus.circle"
        case .same: "equal.circle"
        }
    }
}

struct Change: Identifiable, Sendable {
    typealias Key = SnapshotFact.Key
    let id: Key
    let earlier: SnapshotFact?
    let later: SnapshotFact?
    let state: ChangeFilter
    let differences: [String]

    init(key: Key, earlier: SnapshotFact?, later: SnapshotFact?) {
        id = key
        self.earlier = earlier
        self.later = later
        guard let a = earlier, let b = later else {
            state = earlier == nil ? .added : .absent
            differences = []
            return
        }
        var flags = [String]()
        if a.trust != b.trust { flags.append("Review") }
        if a.supersededBy != b.supersededBy { flags.append(b.supersededBy == nil ? "Replacement cleared" : "Replaced") }
        if a.validFrom != b.validFrom || a.validUntil != b.validUntil { flags.append("Dates") }
        if a.subject != b.subject || a.object != b.object || a.predicate != b.predicate || a.negated != b.negated {
            flags.append("Wording")
        }
        if a.evidenceCount != b.evidenceCount || a.evidence != b.evidence { flags.append("Evidence") }
        if a.origins != b.origins { flags.append("Origins") }
        if a.category != b.category || a.method != b.method || a.confidence != b.confidence { flags.append("Assessment") }
        if flags.isEmpty && a.revision != b.revision { flags.append("Revision") }
        if flags.isEmpty && a.updated != b.updated { flags.append("Timestamp") }
        differences = flags
        state = flags.isEmpty ? .same : .revised
    }
    func visible(_ reveal: Bool) -> SnapshotFact? { later ?? (reveal ? earlier : nil) }
    func matches(_ filter: ChangeFilter) -> Bool {
        filter == .changes ? state != .same : state == filter
    }
}

struct Comparison: Sendable {
    private struct Node: Hashable {
        let project: UUID?
        let entity: String
    }
    private let positions: [Change.Key: Int]
    private let neighbors: [Node: [Int]]
    let rows: [Change]
    let counts: [ChangeFilter: Int]
    let scopesDiffer: Bool
    let hasOverlap: Bool
    let countWidth: CGFloat

    init(earlier: Snapshot, later: Snapshot) {
        scopesDiffer = earlier.scopes != later.scopes
        hasOverlap = !earlier.scopes.isDisjoint(with: later.scopes)
        let keys = Set(earlier.rows.keys).union(later.rows.keys)
        let changes = keys.map { Change(key: $0, earlier: earlier.rows[$0], later: later.rows[$0]) }
        let rank: [ChangeFilter: Int] = [.revised: 0, .added: 1, .absent: 2, .same: 3]
        rows = changes.sorted { a, b in
            if a.state != b.state { return rank[a.state, default: 9] < rank[b.state, default: 9] }
            // Hidden titles never determine ordering.
            let l = a.later?.subject.name ?? "", r = b.later?.subject.name ?? ""
            if l != r { return l < r }
            if a.id.id != b.id.id { return a.id.id < b.id.id }
            return (a.id.project?.uuidString ?? "") < (b.id.project?.uuidString ?? "")
        }
        var index = [Node: [Int]](), map = [Change.Key: Int](), totals = [ChangeFilter: Int]()
        for (i, row) in rows.enumerated() {
            totals[row.state, default: 0] += 1
            if row.state != .same { totals[.changes, default: 0] += 1 }
            map[row.id] = i
            guard let item = row.later else { continue }
            for entity in Set([item.subject, item.object].filter { $0.kind != "value" }.map(\.id)) {
                index[Node(project: item.project, entity: entity), default: []].append(i)
            }
        }
        positions = map
        neighbors = index
        counts = totals
        let widest = rows.reduce(0) { max($0, $1.earlier?.evidenceCount ?? 0, $1.later?.evidenceCount ?? 0) }
        countWidth = max(14, CGFloat(widest.formatted().count) * 8)
    }

    func find(_ key: Change.Key?) -> Change? {
        guard let key, let position = positions[key] else { return nil }
        return rows[position]
    }

    func replacement(of item: SnapshotFact) -> Change? {
        guard let id = item.supersededBy, id != item.id,
              let next = find(.init(project: item.project, id: id)), next.later != nil else { return nil }
        return next
    }

    // An explicit connection between endpoints in the later export. Never join
    // equally named people or infer a consequence across an unverified path.
    func related(to item: SnapshotFact) -> [Change] {
        let a = item.subject.kind == "value" ? [] : neighbors[Node(project: item.project, entity: item.subject.id)] ?? []
        let b = item.object.kind == "value" ? [] : neighbors[Node(project: item.project, entity: item.object.id)] ?? []
        return Set(a).union(b).sorted().compactMap { rows[$0].id == item.key ? nil : rows[$0] }
    }

    func matching(_ filter: ChangeFilter, query: String, reveal: Bool) -> [Change] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { row in
            guard row.matches(filter) else { return false }
            if query.isEmpty { return true }
            return row.later?.searchText.localizedCaseInsensitiveContains(query) == true ||
                (reveal && row.earlier?.searchText.localizedCaseInsensitiveContains(query) == true)
        }
    }
}
