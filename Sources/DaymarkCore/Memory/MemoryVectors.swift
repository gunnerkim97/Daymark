import Foundation

public struct MemoryVectorBatch: Sendable {
    public let settings: MemoryEmbeddingSettings
    public let texts: [String]
    public var numberOfFacts: Int { work.count }
    public var requiresReview: Bool { settings.usesNetwork && !signedLoopback }
    fileprivate let signedLoopback: Bool
    fileprivate let scan: MemoryScan
    fileprivate let work: [Work]
    fileprivate let keys: [String]
    fileprivate let reused: [String: [Float]]
    fileprivate struct Work: Sendable {
        let fact: MemoryFact
        let keys: [String]
    }
}

public struct MemoryVectorProgress: Equatable, Codable, Sendable {
    public let facts: Int
    public let newVectors: Int
    public let reusedVectors: Int
    public let unsupported: Int
    public let remaining: Int
}

extension MemoryFact {
    static func indexedExcerpt(_ text: String) -> String {
        var excerpt = String(text.prefix(2048))
        while excerpt.utf8.count > 2048 { excerpt.removeLast() }
        return excerpt
    }

    /// Each representation occupies the same model space. Stable order gives
    /// priority to the relationship and actual source passage over identity.
    func representations(projectName: String?, settings: MemoryEmbeddingSettings) -> [String] {
        var candidates = [statement]
        if let passage = evidence.first {
            candidates.append(passage.quote)
            if category == .decision || category == .negative || category == .episodic {
                candidates.append("\(category.rawValue.capitalized) in \(passage.title). \(statement). \(passage.quote)")
            }
        }
        if let name = projectName, !name.isEmpty {
            candidates.append("In \(name), \(statement).")
        }
        if subject.kind != .value { candidates.append(subject.name) }
        if object.kind != .value { candidates.append(object.name) }
        if let second = evidence.dropFirst().first { candidates.append(second.quote) }
        var seen = Set<String>()
        var result = [String]()
        for text in candidates {
            let excerpt = Self.indexedExcerpt(text)
            guard settings.accepts(excerpt), seen.insert(excerpt).inserted else { continue }
            result.append(excerpt)
            if result.count == 5 { break }
        }
        return result
    }
}

extension MemoryCatalog {
    func storedVector(_ key: String, dimension: Int?) throws -> [Float]? {
        guard let text = try values("SELECT floats FROM embeddings WHERE key=?", [key]).first,
              let data = Data(base64Encoded: text), data.count.isMultiple(of: 4), data.count > 0,
              data.count <= 16_384, dimension.map({ $0 * 4 == data.count }) ?? true else { return nil }
        var floats = Array(repeating: Float(0), count: data.count / 4)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        guard floats.allSatisfy(\.isFinite), floats.contains(where: { $0 != 0 }) else { return nil }
        return floats
    }

    func storeVector(_ vector: [Float], key: String) throws {
        let text = vector.withUnsafeBytes { Data($0).base64EncodedString() }
        try db.memoryQuery("INSERT OR REPLACE INTO embeddings VALUES (?,?)", [key, text])
    }
}

extension MemoryService {
    public func prepareVectors(limit: Int = 32) throws -> MemoryVectorBatch? {
        try requireDesktop()
        return try withIndex { catalog, scope, scan in
            let settings = scope.policy.embedding
            guard settings.enabled else { return nil }
            let candidates = try catalog.read(MemoryFact.self,
                "SELECT body FROM facts WHERE pending=1 ORDER BY updated DESC,id LIMIT ?", [String(max(1, min(96, limit)))])
            guard !candidates.isEmpty else { return nil }
            let namespace = settings.identity
            var titles = [String: String]()
            var keys = [String]()
            var texts = [String]()
            var reused = [String: [Float]]()
            var work = [MemoryVectorBatch.Work]()
            for fact in candidates {
                if let project = fact.project, titles[fact.projectCode] == nil {
                    let origin = MemorySourceKey(kind: Project.kind, id: project)
                    titles[fact.projectCode] = try catalog.values("SELECT title FROM catalog WHERE origin=?", [origin.key]).first ?? ""
                }
                let phrases = fact.representations(projectName: titles[fact.projectCode], settings: settings)
                let ids = phrases.map { MemoryKey.make("v", namespace, $0) }
                var additional = [(String, String)]()
                for (id, phrase) in zip(ids, phrases) where reused[id] == nil && !keys.contains(id) {
                    if let stored = try catalog.storedVector(id, dimension: settings.dimension) {
                        reused[id] = stored
                    } else {
                        additional.append((id, phrase))
                    }
                }
                guard keys.count + additional.count <= 32 else { break }
                keys += additional.map(\.0)
                texts += additional.map(\.1)
                work.append(.init(fact: fact, keys: ids))
            }
            return MemoryVectorBatch(settings: settings, texts: texts,
                                     signedLoopback: scope.policy.indexOnLoopback && settings.isLoopback && settings.service.credentialProfileID == nil,
                                     scan: scan, work: work, keys: keys, reused: reused)
        }
    }

    func checkEmbedding(_ settings: MemoryEmbeddingSettings, against scan: MemoryScan) throws {
        try database.memoryRead {
            try authorize(scan)
            let scope = try MemoryScope(database, access: access)
            guard scope.policy.embedding == settings else { throw MemoryEmbeddingError.connectionChanged }
            if settings.usesNetwork {
                let profiles = try scope.agentsEnabled ? database.all(AgentProfile.self) : []
                try settings.validate(profiles: profiles)
            }
        }
    }

    /// The desktop reviews the *exact* outgoing batch for a remote endpoint.
    /// Do not hold either database transaction open across model inference.
    @discardableResult
    public func embed(_ batch: MemoryVectorBatch, approved: Bool = false) async throws -> MemoryVectorProgress {
        try requireDesktop()
        guard !batch.requiresReview || approved || batch.texts.isEmpty else {
            throw DaymarkError("Review the exact texts before sending this batch to the embedding server.")
        }
        try checkEmbedding(batch.settings, against: batch.scan)
        let vectors = try await MemoryEmbedder(settings: batch.settings).embed(batch.texts, use: .passage)
        try Task.checkCancellation()
        guard vectors.count == batch.keys.count else { throw MemoryEmbeddingError.invalidResponse }
        try checkEmbedding(batch.settings, against: batch.scan)
        return try withIndex(write: true) { catalog, _, scan in
            guard scan == batch.scan, let state = try catalog.state() else { throw DaymarkError("The reviewed sources changed. Review a fresh batch.") }
            var results = batch.reused
            for (key, floats) in zip(batch.keys, vectors) {
                results[key] = floats
                try catalog.storeVector(floats, key: key)
            }
            var changed = [RustFact]()
            var skipped = 0
            var count = 0
            for item in batch.work {
                let id = item.fact.id
                let pending = try catalog.count("SELECT pending FROM facts WHERE id=?", [id])
                guard pending == 1 else { continue }
                try catalog.db.memoryQuery("UPDATE facts SET pending=? WHERE id=?", [item.keys.isEmpty ? "2" : "0", id])
                if item.keys.isEmpty {
                    skipped += 1
                    continue
                }
                var representations = [[Float]]()
                for (slot, key) in item.keys.enumerated() {
                    guard let vector = results[key] else { throw MemoryEmbeddingError.invalidVector }
                    representations.append(vector)
                    try catalog.db.memoryQuery("INSERT OR REPLACE INTO representations VALUES (?,?,?)", [id, String(slot), key])
                    count += 1
                }
                changed.append(item.fact.edge(vectors: representations))
            }
            try catalog.index.apply(upsert: changed)
            let generation = try catalog.index.stats().generation
            try catalog.save(.init(scan: state.scan, generation: generation, nextChange: state.nextChange,
                                   synced: state.synced, affected: state.affected, indexed: state.indexed))
            return MemoryVectorProgress(facts: changed.count, newVectors: vectors.count, reusedVectors: max(0, count - vectors.count),
                                        unsupported: skipped, remaining: try catalog.count("SELECT COUNT(*) FROM facts WHERE pending=1"))
        }
    }

    @discardableResult
    public func embedLocally(batches: Int = 1) async throws -> MemoryVectorProgress? {
        try requireDesktop()
        var progress: MemoryVectorProgress?
        for _ in 0..<max(1, min(1000, batches)) {
            try Task.checkCancellation()
            guard let batch = try prepareVectors(), !batch.requiresReview else { break }
            let step = try await embed(batch)
            progress = MemoryVectorProgress(facts: step.facts + (progress?.facts ?? 0),
                                            newVectors: step.newVectors + (progress?.newVectors ?? 0),
                                            reusedVectors: step.reusedVectors + (progress?.reusedVectors ?? 0),
                                            unsupported: step.unsupported + (progress?.unsupported ?? 0), remaining: step.remaining)
            if step.remaining == 0 { break }
            await Task.yield()
        }
        return progress
    }
}
