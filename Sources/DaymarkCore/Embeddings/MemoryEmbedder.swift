import Foundation

/// Callers own workspace authorization and the choice of evidence. This type
/// only processes the batch it receives. It never reads from a workspace.
public struct MemoryEmbedder: Sendable {
    private let settings: MemoryEmbeddingSettings
    private let secrets: any AgentSecrets

    public init(settings: MemoryEmbeddingSettings) {
        self.init(settings: settings, secrets: AgentKeychain())
    }

    init(settings: MemoryEmbeddingSettings, secrets: any AgentSecrets) {
        self.settings = settings
        self.secrets = secrets
    }

    public func embed(_ texts: [String], use: MemoryEmbeddingUse) async throws -> [[Float]] {
        try Task.checkCancellation()
        guard settings.enabled else { throw MemoryEmbeddingError.disabled }
        guard texts.count <= 32 else { throw MemoryEmbeddingError.invalidBatch }
        if texts.isEmpty { return [] }
        let limit = use == .passage ? 2048 : 4096
        for (index, text) in texts.enumerated() {
            guard text.utf8.count <= limit, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw MemoryEmbeddingError.invalidText(index: index)
            }
            guard settings.accepts(text) else { throw MemoryEmbeddingError.unsupportedLanguage(index: index) }
        }

        if settings.provider == .localQwen {
            return try await QwenSupervisor.shared.embed(texts, use: use)
        }
        if settings.usesNetwork {
            return try await EmbeddingTransport.embed(texts, use: use, service: settings.service, secrets: secrets)
        }
        guard let model = settings.provider.appleModel else { throw MemoryEmbeddingError.missingAssets }
        if use == .passage && texts.count > 2 {
            // Release the shared Apple model between small groups. An
            // interactive query need not queue behind all 32 passages.
            // Each group opens the intended model again on the actor in
            // case that query used the other language.
            var result = [[Float]]()
            result.reserveCapacity(texts.count)
            for start in stride(from: 0, to: texts.count, by: 2) {
                try Task.checkCancellation()
                let batch = Array(texts[start..<min(start + 2, texts.count)])
                result += try await AppleEmbeddingEngine.shared.embed(batch, model: model)
            }
            try Task.checkCancellation()
            return result
        }
        return try await AppleEmbeddingEngine.shared.embed(texts, model: model)
    }

    static func normalized(_ vector: [Float], dimension: Int) throws -> [Float] {
        guard vector.count == dimension, (1...4096).contains(dimension) else {
            throw MemoryEmbeddingError.invalidVector
        }
        // Accumulate and divide in Double to handle large and tiny finite Float values.
        let norm = vector.reduce(0.0) { $0 + Double($1) * Double($1) }.squareRoot()
        guard norm.isFinite, norm > 0 else { throw MemoryEmbeddingError.invalidVector }
        return vector.map { Float(Double($0) / norm) }
    }
}
