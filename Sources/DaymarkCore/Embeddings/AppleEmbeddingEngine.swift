import Foundation
import NaturalLanguage

struct AppleEmbeddingModel: Sendable {
    let language: NLLanguage
    let identifier: String
    let revision: Int
    let dimension: Int
    let tokenLimit: Int

    var cacheNamespace: String {
        "\(identifier).r\(revision).d\(dimension).t\(tokenLimit).mean"
    }

    init?(_ language: NLLanguage) {
        guard let model = NLContextualEmbedding(language: language) else { return nil }
        self.language = language
        identifier = model.modelIdentifier
        revision = model.revision
        dimension = model.dimension
        tokenLimit = model.maximumSequenceLength
    }

    // Pin a specific descriptor for this process, including across asset updates.
    static let english = AppleEmbeddingModel(.english)
    static let korean = AppleEmbeddingModel(.korean)
}

extension MemoryEmbeddingProvider {
    var appleModel: AppleEmbeddingModel? {
        switch self {
        case .appleEnglish: return .english
        case .appleKorean: return .korean
        default: return nil
        }
    }

    // Script detection deliberately does not select the vector space. A single
    // index always uses one fixed model, including for mixed-language records.
    private static let latin = try! NSRegularExpression(pattern: #"\p{Latin}"#)
    private static let hangul = try! NSRegularExpression(pattern: #"\p{Hangul}"#)
    private static let outsideLatin = try! NSRegularExpression(pattern: #"[\p{Letter}&&[^\p{Latin}]]"#)
    private static let outsideKorean = try! NSRegularExpression(pattern: #"[\p{Letter}&&[^\p{Hangul}\p{Han}\p{Latin}]]"#)

    func acceptsScript(of text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        func contains(_ pattern: NSRegularExpression) -> Bool {
            pattern.firstMatch(in: text, range: range) != nil
        }
        switch self {
        case .appleEnglish: return contains(Self.latin) && !contains(Self.outsideLatin)
        case .appleKorean: return contains(Self.hangul) && !contains(Self.outsideKorean)
        default: return false
        }
    }
}

/// The framework object stays on a single actor. Keep at most one loaded
/// language model and release old model memory on a language change.
actor AppleEmbeddingEngine {
    static let shared = AppleEmbeddingEngine()
    private var loaded: NLContextualEmbedding?

    private func open(_ model: AppleEmbeddingModel) throws -> NLContextualEmbedding {
        if let loaded, loaded.modelIdentifier == model.identifier, loaded.hasAvailableAssets { return loaded }
        loaded?.unload()
        loaded = nil
        guard let source = NLContextualEmbedding(modelIdentifier: model.identifier),
              source.hasAvailableAssets, source.revision == model.revision,
              source.dimension == model.dimension, source.maximumSequenceLength == model.tokenLimit else {
            throw MemoryEmbeddingError.missingAssets
        }
        do { try source.load() } catch { throw MemoryEmbeddingError.missingAssets }
        loaded = source
        return source
    }

    func embed(_ texts: [String], model: AppleEmbeddingModel) throws -> [[Float]] {
        try Task.checkCancellation()
        let source = try open(model)
        var vectors: [[Float]] = []
        vectors.reserveCapacity(texts.count)
        for text in texts {
            try Task.checkCancellation()
            let vector = try autoreleasepool {
                let result: NLContextualEmbeddingResult
                do { result = try source.embeddingResult(for: text, language: model.language) }
                catch { throw MemoryEmbeddingError.appleInference }

                // NLContextualEmbedding truncates to maximumSequenceLength
                // subword tokens. Pool precisely the token vectors it returned.
                var total = [Double](repeating: 0, count: model.dimension)
                var count = 0
                result.enumerateTokenVectors(in: text.startIndex..<text.endIndex) { vector, _ in
                    guard vector.count == model.dimension else { return false }
                    for index in total.indices { total[index] += vector[index] }
                    count += 1
                    return true
                }
                guard count > 0, count == result.sequenceLength else { throw MemoryEmbeddingError.appleInference }
                let mean = total.map { Float($0 / Double(count)) }
                return try MemoryEmbedder.normalized(mean, dimension: model.dimension)
            }
            vectors.append(vector)
        }
        try Task.checkCancellation()
        return vectors
    }
}

/// Device-specific availability belongs in the editor, outside saved settings.
public struct MemoryAppleModelStatus: Sendable {
    public let installed: Bool
    public let revision: Int
    public let dimension: Int
    public let tokenLimit: Int
}

extension MemoryEmbeddingSettings {
    /// Inspect installed assets without requesting a download or loading weights.
    public func appleModelStatus() async -> MemoryAppleModelStatus? {
        guard let model = provider.appleModel else { return nil }
        let installed = NLContextualEmbedding(modelIdentifier: model.identifier)?.hasAvailableAssets == true
        return MemoryAppleModelStatus(installed: installed, revision: model.revision,
                                      dimension: model.dimension, tokenLimit: model.tokenLimit)
    }
}
