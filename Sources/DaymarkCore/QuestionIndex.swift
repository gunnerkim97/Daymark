import Foundation

public struct QuestionIndex: Sendable {
    public struct Row: Identifiable, Sendable {
        public let post: WorkerQuestion
        public let state: WorkerQuestion.State
        public var id: UUID { post.id }
    }
    public struct Group: Identifiable, Sendable {
        public let first: WorkerQuestion
        public let posts: [WorkerQuestion]
        public var id: WorkerQuestion.Key { first.key }
    }
    public let waiting: [Group]
    public let outbox: [Row]
    public let history: [Row]
    public let byID: [UUID: Row]
    public var recipients: Int { waiting.reduce(0) { $0 + $1.posts.count } }
    public var collected: Int { history.filter { $0.state == .collected }.count }

    public init(posts: [WorkerQuestion], runs: [AgentRun]) {
        let ids = Set(posts.map(\.runID))
        let index = Dictionary(uniqueKeysWithValues: runs.lazy.filter { ids.contains($0.id) }.map { ($0.id, $0) })
        let rows = posts.map { Row(post: $0, state: $0.state(for: index[$0.runID])) }
        byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        var open: [WorkerQuestion] = []
        for row in rows where row.state == .waiting { open.append(row.post) }
        open.sort { left, right in
            if left.asked == right.asked { return left.id.uuidString < right.id.uuidString }
            return left.asked < right.asked
        }
        let groups = Dictionary(grouping: open) { $0.key }
        waiting = open.compactMap { post in
            guard let values = groups[post.key], values.first?.id == post.id else { return nil }
            return Group(first: post, posts: values)
        }
        outbox = rows.filter { $0.state == .answered || $0.state == .declined }
        history = rows.filter { !$0.state.pending }
    }
}
