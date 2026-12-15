import Foundation
import DaymarkCore

struct GraphSearchResult: Identifiable, Sendable {
    let hit: WorkspaceSearch.Hit
    let detail: String
    let byMeaning: Bool
    var id: String { "graph.\(hit.kind.rawValue).\(hit.id)" }
    fileprivate let revision: Int
    fileprivate let version: Int64
    fileprivate let nextTransition: Date?

    @MainActor func isCurrent(in model: Workspace) -> Bool {
        model.revision == revision && model.enabled(.memory) && hit.kind.available(in: model)
            && (nextTransition.map { $0 > Date() } ?? true) && model.db.version == version
    }
}

struct GraphSearchPage: Sendable {
    let status: MemoryGraphSearch.Status
    let results: [GraphSearchResult]
}

extension Workspace {
    func graphSearchPage(_ query: String, only kind: WorkspaceSearch.Kind? = nil, limit: Int = 4, byMeaning: Bool = false) async -> GraphSearchPage {
        let empty = GraphSearchPage(status: .unavailable, results: [])
        guard enabled(.memory) else { return GraphSearchPage(status: .needsSetup, results: []) }
        guard !Task.isCancelled, kind?.available(in: self) ?? true else { return empty }
        let start = revision
        let disabled = Set(prefs.disabled.map(\.rawValue))
        let service = MemoryService(database: db)
        let worker = Task.detached(priority: .userInitiated) {
            if byMeaning {
                return try await service.meaningSearch(query, only: kind, limit: limit, disabledModules: disabled)
            }
            return try service.graphSearch(query, only: kind, limit: limit, disabledModules: disabled)
        }
        let page = await withTaskCancellationHandler {
            try? await worker.value
        } onCancel: { worker.cancel() }
        guard let page, !Task.isCancelled, start == revision, enabled(.memory),
              page.version == db.version, page.nextTransition.map({ $0 > Date() }) ?? true else { return empty }
        let results = page.results.filter { $0.hit.kind.available(in: self) }.map {
            GraphSearchResult(hit: $0.hit, detail: $0.detail, byMeaning: byMeaning, revision: start,
                              version: page.version, nextTransition: page.nextTransition)
        }
        return GraphSearchPage(status: page.status, results: results)
    }

    func graphSearch(_ query: String, only kind: WorkspaceSearch.Kind? = nil, limit: Int = 4) async -> [GraphSearchResult] {
        await graphSearchPage(query, only: kind, limit: limit).results
    }
}
