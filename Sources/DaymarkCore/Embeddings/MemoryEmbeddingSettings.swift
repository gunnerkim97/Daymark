import Foundation
import CryptoKit

public enum MemoryEmbeddingProvider: String, CaseIterable, Codable, Sendable {
    case appleEnglish, appleKorean, localQwen, server, off

    public var title: String {
        switch self {
        case .appleEnglish: return "Apple English"
        case .appleKorean: return "Apple Korean"
        case .localQwen: return "Qwen3 on this Mac"
        case .server: return "Compatible server"
        case .off: return "Off"
        }
    }
}

public enum MemoryEmbeddingUse: Sendable { case query, passage }

public enum MemoryEmbeddingTemplate: String, CaseIterable, Codable, Sendable {
    case plain, e5, qwen3

    public func prepare(_ text: String, for use: MemoryEmbeddingUse) -> String {
        switch self {
        case .plain: return text
        case .e5: return (use == .query ? "query: " : "passage: ") + text
        case .qwen3:
            return use == .query
                ? "Instruct: Find a relevant personal workspace passage that answers the question.\nQuery:" + text
                : text
        }
    }
}

/// A declaration of the server's pooling configuration. There is no standard
/// pooling parameter on /v1/embeddings. The host must supply one vector per input.
public enum MemoryEmbeddingPooling: String, CaseIterable, Codable, Sendable {
    case model, mean, cls, last
}

/// Only a reference to a Keychain item scoped by AgentProfile. Do not duplicate
/// agent history, API keys, account names, or model prices in this preference.
private struct EmbeddingCredential: Codable, Equatable, Sendable {
    let id: UUID
    let provider: AgentProvider
    let scope: String
}

public struct MemoryEmbeddingService: Codable, Equatable, Sendable {
    public var endpoint: String
    public var model: String
    public var revision: String
    public var dimension: Int
    public var template: MemoryEmbeddingTemplate
    public var pooling: MemoryEmbeddingPooling
    private var credential: EmbeddingCredential?

    public init(endpoint: String, model: String, revision: String, dimension: Int,
                template: MemoryEmbeddingTemplate = .plain, pooling: MemoryEmbeddingPooling = .model) {
        self.endpoint = endpoint
        self.model = model
        self.revision = revision
        self.dimension = dimension
        self.template = template
        self.pooling = pooling
    }

    // Validate at the persistence boundary as well as in the editor. In
    // particular, reject a draft containing URL credentials before any writer
    // can serialize it into workspace settings or a backup.
    public func encode(to encoder: Encoder) throws {
        try validate()
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(endpoint, forKey: .endpoint)
        try container.encode(model, forKey: .model)
        try container.encode(revision, forKey: .revision)
        try container.encode(dimension, forKey: .dimension)
        try container.encode(template, forKey: .template)
        try container.encode(pooling, forKey: .pooling)
        try container.encodeIfPresent(credential, forKey: .credential)
    }

    /// Matches the optional, separately launched local ONNX example in scripts/embeddings.
    public static let multilingualE5 = MemoryEmbeddingService(
        endpoint: "http://127.0.0.1:8765/v1", model: "intfloat/multilingual-e5-small",
        revision: "614241f622f53c4eeff9890bdc4f31cfecc418b3", dimension: 384, template: .e5, pooling: .mean
    )

    /// The alias and Q8_0 weights match the llama.cpp example in docs/Embeddings.md.
    public static let qwen3 = MemoryEmbeddingService(
        endpoint: "http://127.0.0.1:8080/v1", model: "qwen3-embedding-0.6b-q8_0",
        revision: "370f27d7550e0def9b39c1f16d3fbaa13aa67728-Q8_0", dimension: 1024, template: .qwen3, pooling: .last
    )

    public var credentialProfileID: UUID? { credential?.id }

    public mutating func useCredential(from profile: AgentProfile?) throws {
        guard let profile else { credential = nil; return }
        guard profile.hasKey, profile.provider.supportsEmbeddings else {
            throw MemoryEmbeddingError.connectionChanged
        }
        _ = try profile.validatedEndpoint()
        _ = try EmbeddingEndpoint(profile.endpoint)
        endpoint = profile.endpoint
        credential = EmbeddingCredential(id: profile.id, provider: profile.provider, scope: profile.credentialScope)
    }

    /// A changed endpoint cannot inherit the original credential, even if a
    /// settings blob was edited outside Daymark.
    func credentialProfile() throws -> AgentProfile? {
        guard let credential else { return nil }
        var profile = AgentProfile(provider: credential.provider, model: model, endpoint: endpoint)
        profile.id = credential.id
        profile.hasKey = true
        guard profile.provider.supportsEmbeddings, profile.credentialScope == credential.scope,
              (try? profile.validatedEndpoint()) != nil else { throw MemoryEmbeddingError.connectionChanged }
        return profile
    }

    func validate() throws {
        _ = try EmbeddingEndpoint(endpoint)
        guard Self.validID(model) else { throw MemoryEmbeddingError.invalidModel }
        guard Self.validID(revision) else { throw MemoryEmbeddingError.invalidRevision }
        guard (1...4096).contains(dimension) else { throw MemoryEmbeddingError.invalidDimension }
        _ = try credentialProfile()
    }

    private static func validID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 240 && value.unicodeScalars.allSatisfy {
            !$0.properties.isWhitespace && !CharacterSet.controlCharacters.contains($0)
        }
    }

    var cacheNamespace: String {
        // Keep endpoint paths and Keychain identifiers out of index filenames.
        // This digest identifies configuration. It never represents content.
        let parts = [endpoint, model, revision, String(dimension), template.rawValue,
                     pooling.rawValue, credential?.scope ?? ""]
        let bytes = parts.map { "\($0.utf8.count):\($0)" }.joined()
        let digest = SHA256.hash(data: Data(bytes.utf8)).map { String(format: "%02x", $0) }.joined()
        return "server.\(digest)"
    }
}

public struct MemoryEmbeddingSettings: Codable, Equatable, Sendable {
    public var provider: MemoryEmbeddingProvider
    public var service: MemoryEmbeddingService

    public init(provider: MemoryEmbeddingProvider = .appleEnglish, service: MemoryEmbeddingService = .multilingualE5) {
        self.provider = provider
        self.service = service
    }

    /// The caller keys query and passage vectors separately. Bump the pipeline
    /// version when preprocessing, normalization or pooling behavior changes.
    public var identity: String {
        let namespace: String
        switch provider {
        case .appleEnglish, .appleKorean:
            namespace = provider.rawValue + "." + (provider.appleModel?.cacheNamespace ?? "unavailable")
        case .localQwen:
            namespace = LocalQwen.identity
        case .server:
            namespace = service.cacheNamespace
        case .off:
            namespace = "off"
        }
        return "daymark.embedding.v1.l2." + namespace
    }

    public var displayName: String { usesNetwork ? service.model : provider.title }
    public var usesNetwork: Bool { provider == .server }
    public var enabled: Bool { provider != .off }
    public var isLoopback: Bool { usesNetwork && (try? EmbeddingEndpoint(service.endpoint).isLoopback) == true }

    public var dimension: Int? {
        if provider == .localQwen { return 1024 }
        return usesNetwork ? service.dimension : provider.appleModel?.dimension
    }

    /// Cheap script guard before batching. This does not claim to identify
    /// languages with certainty from short, mixed-script titles.
    public func accepts(_ text: String) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch provider {
        case .off: return false
        case .server, .localQwen: return true
        case .appleEnglish, .appleKorean: return provider.acceptsScript(of: text)
        }
    }

    /// No downloads, credential access or model calls. Use this before saving
    /// a draft. Asset availability is checked at inference time.
    public func validate() throws {
        try service.validate()
    }

    /// Pass only profiles from enabled modules before using a saved server.
    public func validate(profiles: [AgentProfile]) throws {
        try validate()
        guard usesNetwork, let profile = try service.credentialProfile() else { return }
        guard profiles.contains(where: { $0.hasKey && $0.credentialScope == profile.credentialScope }) else {
            throw MemoryEmbeddingError.connectionChanged
        }
    }
}

extension AgentProvider {
    public var supportsEmbeddings: Bool {
        switch self {
        case .llamaCpp, .omlx, .lmStudio, .ollama, .openAI, .compatible, .gemini: return true
        default: return false
        }
    }
}
