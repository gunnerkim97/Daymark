import DaymarkCore
import Foundation
import SwiftUI

/// The sheet owns the only copy of its request, reply and edits. A new
/// workspace revision revalidates displayed text without resending anything.
@MainActor
final class MemoryExtractionFlow: ObservableObject {
    enum Stage {
        case passages, sources, related, preview, waiting, suggestions, edit, saving, unavailable

        var title: String {
            switch self {
            case .passages: "Select passages"
            case .sources: "Choose a source"
            case .related: "Related passages"
            case .preview: "Review request"
            case .waiting: "Checking passages"
            case .suggestions: "Review suggestions"
            case .edit: "Edit relationship"
            case .saving: "Saving proposals"
            case .unavailable: "Source unavailable"
            }
        }
    }

    @Published private(set) var stage = Stage.passages
    @Published private(set) var selected = [MemoryExtraction.Passage]()
    @Published private(set) var source: MemorySourceKey?
    @Published private(set) var sourceTitle = ""
    @Published private(set) var query = ""
    @Published private(set) var page: MemoryExtraction.Page?
    @Published private(set) var sources = [MemorySourceSummary]()
    @Published private(set) var related = [MemoryExtraction.Related]()
    @Published private(set) var offset = 0
    @Published private(set) var request: MemoryExtraction.Request?
    @Published private(set) var review: MemoryExtraction.Review?
    @Published private(set) var busy = false
    @Published private(set) var rechecking = false
    @Published private(set) var problem: String?
    @Published var profileID: UUID?
    @Published var approved = false
    @Published var kept = Set<UUID>()
    @Published var position = 0
    @Published var edit: MemoryExtraction.Suggestion?
    @Published var onlySelected = false

    private var url: URL?
    private var anchor: MemoryFact?
    private var operation: Task<Void, Never>?
    private var generation = UUID()

    var bytes: Int { selected.reduce(0) { $0 + $1.bytes } }
    var hasNext: Bool {
        stage == .sources ? sources.count > MemoryExtraction.pageLength : page?.hasMore == true
    }
    var canGoBack: Bool {
        switch stage {
        case .sources, .related: source != nil
        case .preview, .edit: true
        default: false
        }
    }
    var sending: Bool { stage == .waiting || stage == .saving }

    func start(database: URL, fact: MemoryFact) {
        guard url == nil else { return }
        url = database
        anchor = fact
        if let proof = fact.evidence.first(where: { $0.source.kind != MemoryEntry.kind }) {
            choose(proof.source, title: proof.title)
        } else { browse() }
    }

    func browse() {
        stage = .sources
        onlySelected = false
        query = ""
        load(at: 0)
    }

    func findRelated() {
        stage = .related
        onlySelected = false
        query = ""
        load(at: 0)
    }

    func choose(_ key: MemorySourceKey, title: String) {
        source = key
        sourceTitle = title
        stage = .passages
        onlySelected = false
        query = ""
        load(at: 0)
    }

    func back() {
        guard canGoBack, !sending, !rechecking else { return }
        stop()
        problem = nil
        switch stage {
        case .edit:
            edit = nil
            stage = .suggestions
        case .sources, .related:
            if let source { choose(source, title: sourceTitle) }
        case .preview:
            request = nil
            approved = false
            stage = .passages
            if page == nil { load(at: offset) }
        default: break
        }
    }

    func search(_ text: String) {
        query = text
        load(at: 0, debounce: !text.isEmpty)
    }

    func turn(_ direction: Int) {
        load(at: max(offset + direction * MemoryExtraction.pageLength, 0))
    }

    private func load(at start: Int, debounce: Bool = false) {
        guard let anchor else { return }
        offset = start
        page = nil
        sources = []
        related = []
        let match = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let selection = selected
        @Sendable func service(_ database: Database) throws -> MemoryService {
            let memory = MemoryService(database: database)
            if !selection.isEmpty {
                try memory.validateExtractionSelection(for: anchor, passages: selection)
            }
            return memory
        }
        if stage == .related {
            work { db in
                try service(db).relatedExtractionPassages(for: anchor)
            } done: { self.related = $0 }
        } else if stage == .sources {
            work(debounce: debounce) { db in
                try service(db).extractionSources(for: anchor, matching: match, offset: start)
            } done: { self.sources = $0 }
        } else if let source {
            if rechecking { sourceTitle = "Source" }
            work(debounce: debounce) { db in
                try service(db).extractionPassages(for: anchor, source: source, matching: match, offset: start)
            } done: { value in
                self.page = value
                if let title = value.passages.first?.evidence.title { self.sourceTitle = title }
                else if start == 0 && match.isEmpty { self.sourceTitle = "No available passages" }
            }
        }
    }

    func toggle(_ row: MemoryExtraction.Passage) {
        guard row.selectable else { return }
        if selected.contains(row) {
            selected.removeAll { $0.id == row.id }
            if selected.isEmpty { onlySelected = false }
            problem = nil
        } else if selected.count >= MemoryExtraction.passageLimit || row.bytes + bytes > MemoryExtraction.byteLimit {
            problem = "Choose up to six passages and 12,000 UTF-8 bytes in total."
        } else {
            selected.append(row)
            problem = nil
        }
    }

    func preview(_ profile: AgentProfile) {
        guard let anchor, !selected.isEmpty, !busy else { return }
        let chosen = selected
        work { db in
            try MemoryService(database: db).previewExtraction(for: anchor, passages: chosen, profile: profile)
        } done: { value in
            self.approved = false
            self.request = value
            self.stage = .preview
        }
    }

    func send() {
        guard approved, let request, stage == .preview, !busy else { return }
        approved = false
        stage = .waiting
        work { db in
            let reply = try await AgentService(database: db).extractRelationships(request, approved: true)
            return try MemoryService(database: db).reviewExtraction(reply)
        } done: { value in
            self.review = value
            self.position = 0
            self.request = nil
            self.kept = []
            self.stage = .suggestions
        }
    }

    func edit(_ item: MemoryExtraction.Suggestion) {
        edit = item
        stage = .edit
    }

    func finishEditing() {
        guard let review, let edit, MemoryExtraction.issue(edit) == nil else { return }
        let edits = review.rows.map { $0.id == edit.id ? edit : $0.suggestion }
        work { db in
            try MemoryService(database: db).reviewExtraction(review.reply, edits: edits)
        } done: { value in
            self.acceptReview(value)
            self.kept.remove(edit.id)
            self.edit = nil
            self.stage = .suggestions
        }
    }

    private func acceptReview(_ value: MemoryExtraction.Review) {
        if let review {
            for (before, after) in zip(review.rows, value.rows) where before != after || !after.eligible {
                kept.remove(after.id)
            }
        }
        review = value
    }

    func save(_ done: @escaping () -> Void) {
        guard stage == .suggestions, !busy, let review, !kept.isEmpty,
              !review.categoryConflict(keeping: kept) else { return }
        stage = .saving
        let ids = kept
        work { db in
            _ = try MemoryService(database: db).saveExtraction(review, keeping: ids)
        } done: { done() }
    }

    func changed() {
        guard !sending, stage != .unavailable else { return }
        rechecking = true
        // The last page can belong to a different, unselected source.
        // A request only validates its own passages. Drop the hidden page
        // so Back cannot redisplay stale text after a workspace change.
        if stage != .passages, source != nil {
            page = nil
            sourceTitle = "Source"
        }
        if let review {
            let edits = review.rows.map(\.suggestion)
            work { db in
                try MemoryService(database: db).reviewExtraction(review.reply, edits: edits)
            } done: { self.acceptReview($0) }
        } else if let request {
            work { db in try MemoryService(database: db).validateExtractionPreview(request) } done: {}
        } else { load(at: offset) }
    }

    func cancelRequest() {
        guard stage == .waiting else { return }
        operation?.cancel()
    }

    func stop() {
        generation = UUID()
        operation?.cancel()
        operation = nil
        busy = false
        rechecking = false
    }

    private func fail(_ error: Error) {
        let cancelled = error is CancellationError
        problem = cancelled ? "Cancelled. The provider may already have received the request." : error.localizedDescription
        if rechecking {
            approved = false
            selected = []
            request = nil
            edit = nil
            review = nil
            sources = []
            related = []
            page = nil
            sourceTitle = ""
            query = ""
            kept = []
            stage = .unavailable
        } else {
            // Permissions can change while a read, response or write is
            // pending. Hide retained text until its versions are current.
            let message = problem
            if sending {
                request = nil
                stage = stage == .saving ? .suggestions : .passages
                kept = []
            }
            changed()
            problem = message
            return
        }
        rechecking = false
    }

    private func work<T: Sendable>(debounce: Bool = false,
                                   perform: @escaping @Sendable (Database) async throws -> T,
                                   done: @escaping (T) -> Void) {
        guard let url else { return }
        operation?.cancel()
        let ticket = UUID()
        generation = ticket
        problem = nil
        busy = true
        operation = Task { [weak self] in
            defer {
                if let self, ticket == self.generation {
                    self.busy = false
                    self.rechecking = false
                    self.operation = nil
                }
            }
            do {
                if debounce { try await Task.sleep(for: .milliseconds(150)) }
                try Task.checkCancellation()
                let value = try await Self.background(url, perform)
                guard ticket == self?.generation else { return }
                done(value)
            } catch {
                if let self, ticket == self.generation { self.fail(error) }
            }
        }
    }

    nonisolated private static func background<T: Sendable>(
        _ url: URL, _ work: @Sendable (Database) async throws -> T
    ) async throws -> T {
        try await work(Database(url: url))
    }
}
