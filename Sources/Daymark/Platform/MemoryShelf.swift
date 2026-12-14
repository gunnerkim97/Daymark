import Foundation
import SwiftUI
import DaymarkCore

extension ShapeStyle where Self == Color {
    static var memoryInk: Color { Color.adaptive(0x3455AB, 0x9CB7FF) }
}

extension MemoryClass {
    var title: String {
        switch self {
        case .semantic: "Fact"
        case .episodic: "Event"
        case .procedural: "Process"
        case .preference: "Preference"
        case .decision: "Decision"
        case .negative: "Setback"
        case .prospective: "Next step"
        }
    }
    var symbol: String {
        switch self {
        case .semantic: "text.book.closed"
        case .episodic: "calendar"
        case .procedural: "list.number"
        case .preference: "slider.horizontal.3"
        case .decision: "signpost.right"
        case .negative: "arrow.uturn.left"
        case .prospective: "arrow.forward.circle"
        }
    }
    var color: Color {
        switch self {
        case .semantic: .memoryInk
        case .episodic: .tide
        case .procedural: .iris
        case .preference: .tide
        case .decision: .good
        case .negative: .coral
        case .prospective: .amber
        }
    }
}

extension MemoryTrust {
    var tint: Color {
        switch self {
        case .confirmed: .good
        case .statement: .tide
        case .inference: .iris
        case .proposal, .speculative: .amber
        case .rejected: .coral
        }
    }
}

struct MemoryOverview: Sendable, Equatable {
    let stats: MemoryStats
    let recent: [MemoryFact]
    let frequent: [MemoryFrequency]
    let receipts: [MemoryReceipt]

    init(_ service: MemoryService, project: UUID? = nil) throws {
        stats = try service.stats(project: project)
        recent = try service.timeline(project: project, filter: .current, limit: 8)
        frequent = try service.frequent(project: project, limit: 5)
        receipts = try service.receipts(project: project, limit: 5)
    }
}

/// Indexing never monopolizes the main workspace connection. Keep a single
/// refresh per workspace and discard superseded display state immediately.
@MainActor
final class MemoryShelf: ObservableObject {
    @Published private(set) var overview: MemoryOverview?
    @Published private(set) var message: String?
    @Published private(set) var updating = false
    @Published private(set) var progress: Int?
    @Published private(set) var revision: Int64 = 0
    private var worker: Task<Void, Never>?
    private var epoch = UUID()
    private var applied: UUID?
    private var refreshQueued = false
    private var wasOn = false
    private var cleared = false

    deinit { worker?.cancel() }

    func schedule(_ url: URL, policy: MemoryPolicy?, enabled: Bool, scheduled: Bool, rebuild: Bool = false) {
        let active = enabled && policy?.enabled == true
        if scheduled && !active { return }
        if !active && !wasOn && (policy == nil || cleared) { return }
        if active, updating, applied == policy?.revision, !rebuild {
            // A long first build must survive ordinary workspace changes.
            // Drop displayed private text now and coalesce further requests.
            if !scheduled {
                overview = nil
                revision &+= 1
                refreshQueued = true
            }
            return
        }
        refreshQueued = false
        let token = UUID()
        epoch = token
        worker?.cancel()
        if !active || policy?.embedding.provider != .localQwen { LocalQwen.unload() }
        if !scheduled || !active || applied != policy?.revision {
            overview = nil
            message = nil
            progress = nil
            revision &+= 1
        }
        wasOn = active
        updating = active
        applied = policy?.revision
        if !active {
            cleared = true
            worker = Task.detached(priority: .utility) {
                guard !Task.isCancelled, let db = try? Database(url: url),
                      (try? MemoryPolicy.current(db).enabled) == false || !enabled else { return }
                try? MemoryService(database: db).clearIndex()
            }
            return
        }
        cleared = false
        let background = Task.detached(priority: .utility) { [weak self] in
            do {
                if !rebuild && !scheduled { try await Task.sleep(for: .milliseconds(180)) }
                let db = try Database(url: url)
                let service = MemoryService(database: db)
                let report = try service.synchronize(rebuild: rebuild)
                let first = try MemoryOverview(service)
                try Task.checkCancellation()
                guard await self?.publish(first, token, running: report.pendingEmbeddings > 0,
                                          url: url, policy: policy) == true else { return }
                var remaining = report.pendingEmbeddings
                var last = ContinuousClock.now
                while remaining > 0 {
                    try Task.checkCancellation()
                    guard await self?.resumeQueued(token, url: url, policy: policy) == false else { return }
                    guard let batch = try service.prepareVectors(), !batch.requiresReview else { break }
                    let step = try await service.embed(batch)
                    remaining = step.remaining
                    if last.duration(to: .now) >= .milliseconds(750) {
                        await self?.update(remaining, token)
                        last = .now
                    }
                }
                try Task.checkCancellation()
                if report.pendingEmbeddings > 0 {
                    let latest = try MemoryOverview(service)
                    _ = await self?.publish(latest, token, running: false, url: url, policy: policy)
                }
            } catch is CancellationError { return }
            catch {
                if !Task.isCancelled, await self?.resumeQueued(token, url: url, policy: policy) == false {
                    await self?.fail(error.localizedDescription, token, keepOverview: error is LocalQwenError)
                }
            }
        }
        worker = background
    }

    private func resumeQueued(_ token: UUID, url: URL, policy: MemoryPolicy?) -> Bool {
        guard epoch == token else { return true }
        guard refreshQueued else { return false }
        updating = false
        schedule(url, policy: policy, enabled: true, scheduled: false)
        return true
    }

    private func publish(_ overview: MemoryOverview, _ token: UUID, running: Bool,
                         url: URL, policy: MemoryPolicy?) -> Bool {
        guard !resumeQueued(token, url: url, policy: policy) else { return false }
        if self.overview != overview {
            self.overview = overview
            revision &+= 1
        }
        updating = running
        progress = running ? overview.stats.pendingVectors : nil
        message = nil
        return true
    }

    private func update(_ count: Int, _ token: UUID) {
        guard token == epoch else { return }
        progress = count
    }

    private func fail(_ details: String, _ token: UUID, keepOverview: Bool) {
        guard token == epoch else { return }
        if !keepOverview, overview != nil { overview = nil; revision &+= 1 }
        message = details
        updating = false
        progress = nil
    }
}

extension Workspace {
    var memoryPolicy: MemoryPolicy? { items(MemoryPolicy.self).first }
    func refreshMemory(scheduled: Bool = false, rebuild: Bool = false) {
        memoryShelf.schedule(db.url, policy: memoryPolicy, enabled: enabled(.memory), scheduled: scheduled, rebuild: rebuild)
    }

    /// Use separate WAL readers for large batches and retrieval previews.
    func memoryJob<T: Sendable>(_ operation: @escaping @Sendable (MemoryService) async throws -> T) async throws -> T {
        let url = db.url
        let work = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try await operation(MemoryService(database: Database(url: url)))
        }
        return try await withTaskCancellationHandler {
            let output = try await work.value
            try Task.checkCancellation()
            return output
        } onCancel: { work.cancel() }
    }
}
