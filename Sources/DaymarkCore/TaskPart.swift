import Foundation

/// A work estimate can be divided without changing the identity other records
/// reference. The original task is the last part. Never infer completion by
/// counting the other parts because a person can edit or remove them.
public struct TaskPart: Codable, Equatable, Sendable {
    public static let limit = 16
    public let originalID: UUID
    public let number: Int
    public let total: Int
    public var label: String { "Part \(number) of \(total)" }

    public func valid(for id: UUID) -> Bool {
        (2...Self.limit).contains(total) && (1...total).contains(number) && ((number == total) == (originalID == id))
    }
}

#if !os(iOS)
public struct TaskDivisionRequest: Equatable, Sendable {
    public var count: Int
    public var byStep: Bool
    public var names: [String]
    /// Nil preserves the original time. A non-nil plan seeks a slot for
    /// every part, leaving unrelated tasks where they already are.
    public var plan: PlannerRequest?

    public init(count: Int, byStep: Bool = false, names: [String] = [], plan: PlannerRequest? = nil) {
        self.count = count
        self.byStep = byStep
        self.names = names
        self.plan = plan
    }
}

#endif

public extension WorkItem {
    var canDivide: Bool {
        !isDone && part == nil && repetition == .never && nextID == nil && duration > 1
    }
}
