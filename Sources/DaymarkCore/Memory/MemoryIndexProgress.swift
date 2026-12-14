import Foundation

/// Count work inside one synchronization attempt. These are input counts,
/// including checks that can reject a source or retire a relationship.
/// A transactional commit and reauthorization still have to succeed.
public struct MemoryIndexProgress: Equatable, Sendable {
    public enum Phase: String, Sendable {
        case checking, records, names, totals, relationships, lookups, compacting, verifying
    }

    public let phase: Phase
    public let processed: Int
    public let total: Int?
    public let attempt: Int
    public let sequence: Int
    public let elapsed: TimeInterval
    public typealias Observer = @Sendable (MemoryIndexProgress) -> Void
}

/// Only created for an explicit desktop observer. Called synchronously
/// from the indexing thread. Never disclose titles, identifiers or content.
/// Observers must only enqueue work. Re-entering a workspace here could
/// interfere with the active transaction.
final class MemoryIndexReporter {
    private let report: MemoryIndexProgress.Observer
    private let clock: () -> TimeInterval
    private let start: TimeInterval
    private var previous: TimeInterval
    private var sequence = 0
    private var attempt = 0

    init(_ report: @escaping MemoryIndexProgress.Observer,
         clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.report = report
        self.clock = clock
        let time = clock()
        self.start = time
        self.previous = time
    }

    func begin() {
        attempt += 1
        send(.checking)
    }

    func send(_ phase: MemoryIndexProgress.Phase, completed: Int = 0, total: Int? = nil) {
        // Sample the clock only once per 64 records. The first and last
        // values of every measured phase are unconditional.
        let boundary = completed == 0 || completed == total
        guard boundary || completed.isMultiple(of: 64) else { return }
        let time = clock()
        guard boundary || time - previous >= 0.5 else { return }
        previous = time
        sequence += 1
        report(.init(phase: phase, processed: completed, total: total,
                     attempt: attempt, sequence: sequence, elapsed: max(0, time - start)))
    }
}
