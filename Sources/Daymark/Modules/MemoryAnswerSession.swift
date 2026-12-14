import SwiftUI
import DaymarkCore

@MainActor
final class MemoryAnswerSession: ObservableObject, Identifiable {
    enum Stage { case select, review, sending, finished, unavailable }
    let id = UUID()
    let project: UUID?
    @Published private(set) var sources: [MemoryAnswer.Source]
    @Published private(set) var selected = Set<Int>()
    @Published var question: String
    @Published var profileID: UUID?
    @Published private(set) var stage = Stage.select
    @Published private(set) var request: MemoryAnswer.Request?
    @Published private(set) var reply: MemoryAnswer.Reply?
    @Published private(set) var problem: String?
    @Published private(set) var busy = false
    @Published private(set) var checking = false
    @Published var approved = false

    private var url: URL?
    private var operation: Task<Void, Never>?
    private var ticket = UUID()

    init(question: String, sources: [MemoryAnswer.Source], project: UUID?) {
        self.question = question
        self.sources = sources
        self.project = project
    }

    var canPreview: Bool {
        stage == .select && !busy && !selected.isEmpty && profileID != nil &&
            !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && question.count <= MemoryAnswer.questionLimit
    }

    func start(_ url: URL) {
        self.url = url
        refresh()
    }

    func toggle(_ id: Int) {
        guard stage == .select, !busy, sources.contains(where: { $0.id == id }) else { return }
        if selected.contains(id) { selected.remove(id) }
        else if selected.count < MemoryAnswer.limit { selected.insert(id) }
        problem = nil
    }

    func preview(_ profile: AgentProfile) {
        guard canPreview, profileID == profile.id else { return }
        let picks = sources.filter { selected.contains($0.id) }
        let question = question, project = project
        work { db in
            try MemoryService(database: db).previewAnswer(question, sources: picks, project: project, profile: profile)
        } done: { [weak self] request in
            self?.request = request
            self?.approved = false
            self?.stage = .review
        }
    }

    func send() {
        guard !busy, stage == .review, approved, let request else { return }
        approved = false
        stage = .sending
        work { db in
            try await AgentService(database: db).answerFromMemory(request, approved: true)
        } done: { [weak self] reply in
            self?.reply = reply
            self?.stage = .finished
        }
    }

    func edit() {
        stop()
        reply = nil
        request = nil
        problem = nil
        stage = .select
        refresh()
    }

    func stop() {
        operation?.cancel()
        operation = nil
        ticket = UUID()
        approved = false
        busy = false
        checking = false
    }

    private func unavailable() {
        stop()
        sources = []
        selected = []
        question = ""
        request = nil
        reply = nil
        problem = nil
        stage = .unavailable
    }

    func refresh() {
        guard stage != .unavailable, stage != .sending else { return }
        let sources = sources, project = project, preview = request
        checking = true
        approved = false
        work(revalidate: true) { db in
            let memory = MemoryService(database: db)
            if let preview {
                try memory.checkAnswerPreview(preview)
            } else {
                for start in stride(from: 0, to: sources.count, by: MemoryAnswer.limit) {
                    try memory.checkAnswerSources(Array(sources.dropFirst(start).prefix(MemoryAnswer.limit)), project: project)
                }
            }
        } done: { _ in }
    }

    private func work<T: Sendable>(revalidate: Bool = false,
                                   perform: @escaping @Sendable (Database) async throws -> T,
                                   done: @escaping (T) -> Void) {
        guard let url else { return }
        operation?.cancel()
        let current = UUID()
        ticket = current
        busy = true
        if !revalidate { problem = nil }
        operation = Task { [weak self] in
            defer {
                if self?.ticket == current {
                    self?.busy = false
                    self?.checking = false
                    self?.operation = nil
                }
            }
            do {
                let result = try await Self.background(url, perform)
                guard self?.ticket == current else { return }
                done(result)
            } catch {
                guard let self, self.ticket == current else { return }
                if revalidate { self.unavailable(); return }
                if self.stage == .sending {
                    self.edit()
                    self.problem = "Couldn’t obtain a cited reply. Check your sources and connection before trying again."
                } else {
                    self.problem = error.localizedDescription
                    self.refresh()
                }
            }
        }
    }

    nonisolated private static func background<T: Sendable>(
        _ url: URL, _ work: @Sendable (Database) async throws -> T
    ) async throws -> T {
        try Task.checkCancellation()
        return try await work(Database(url: url))
    }
}
