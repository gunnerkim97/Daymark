import Foundation

extension MemoryAtlasRequest {
    public var canPage: Bool { lens == .history || lens == .topics || (lens == .links && isolate == nil) }

    /// Look ahead a bounded distance using exactly the same field matching as
    /// the current page. The caller reads the resulting page again for display.
    /// No receipt is written and there is no server or embedding fallback.
    public func olderMatch(from service: MemoryService, project: UUID?, pages: Int = 10) throws -> Self {
        guard canPage, (1...10).contains(pages), offset >= 0, offset <= Int.max - Self.pageSize * pages else {
            throw DaymarkError("Choose a set of dated records to continue.")
        }
        var next = self
        for _ in 0..<pages {
            try Task.checkCancellation()
            next.offset += Self.pageSize
            let window = try next.read(from: service, project: project)
            if !window.facts.isEmpty || !window.more { break }
        }
        try Task.checkCancellation()
        return next
    }
}
