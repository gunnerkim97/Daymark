import Foundation
import CFNetwork

struct EmbeddingEndpoint: Sendable {
    let url: URL
    let isLoopback: Bool

    init(_ base: String) throws {
        // Require explicit, unescaped addresses. Disallow URL credentials,
        // key-bearing query strings, ambiguous hosts and path traversal.
        guard base.utf8.count <= 1024, !base.contains("%"), !base.contains("\\"),
              var components = URLComponents(string: base, encodingInvalidCharacters: false),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil, components.fragment == nil, components.query == nil,
              components.port.map({ (1...65535).contains($0) }) ?? true,
              !components.path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              components.path.split(separator: "/").last?.lowercased() != "embeddings",
              components.path.utf8.allSatisfy({ byte in
                  (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                      || "-._~/".utf8.contains(byte)
              })
        else { throw MemoryEmbeddingError.invalidEndpoint }

        // Use an IP literal for loopback, even when the user typed localhost.
        // An arbitrary DNS name can never opt into local-only behavior.
        if host == "localhost" { components.host = "127.0.0.1" }
        isLoopback = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        guard isLoopback || scheme == "https", let resolved = components.url else {
            throw MemoryEmbeddingError.invalidEndpoint
        }
        url = resolved.appendingPathComponent("embeddings")
    }
}

private final class EmbeddingSessionPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // Rely on system TLS verification. No ambient HTTP credentials or prompts.
        let serverTrust = challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
        completionHandler(serverTrust ? .performDefaultHandling : .cancelAuthenticationChallenge, nil)
    }
}

enum EmbeddingTransport {
    private static let maxBodyBytes = 4 * 1024 * 1024
    private static let local = makeSession(loopback: true)
    private static let remote = makeSession(loopback: false)

    private static func makeSession(loopback: Bool) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 90
        if loopback {
            config.connectionProxyDictionary = [
                kCFNetworkProxiesHTTPEnable as String: false,
                kCFNetworkProxiesHTTPSEnable as String: false,
                kCFNetworkProxiesSOCKSEnable as String: false,
                kCFNetworkProxiesProxyAutoConfigEnable as String: false,
                kCFNetworkProxiesProxyAutoDiscoveryEnable as String: false
            ]
        }
        return URLSession(configuration: config, delegate: EmbeddingSessionPolicy(), delegateQueue: nil)
    }

    private struct Payload: Encodable {
        let model: String
        let input: [String]
        let encoding_format = "float"
    }

    static func request(_ texts: [String], use: MemoryEmbeddingUse, service: MemoryEmbeddingService,
                        secrets: any AgentSecrets) throws -> URLRequest {
        try service.validate()
        let endpoint = try EmbeddingEndpoint(service.endpoint)
        var request = URLRequest(url: endpoint.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let input = texts.map { service.template.prepare($0, for: use) }
        request.httpBody = try JSONEncoder().encode(Payload(model: service.model, input: input))
        if let profile = try service.credentialProfile() {
            try Task.checkCancellation()
            guard let key = try? secrets.read(profile), !key.isEmpty, key.utf8.count <= 8192,
                  key.utf8.allSatisfy({ (33...126).contains($0) })
            else { throw MemoryEmbeddingError.credentialUnavailable }
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    static func embed(_ texts: [String], use: MemoryEmbeddingUse, service: MemoryEmbeddingService,
                      secrets: any AgentSecrets) async throws -> [[Float]] {
        let request = try request(texts, use: use, service: service, secrets: secrets)
        let session = try EmbeddingEndpoint(service.endpoint).isLoopback ? local : remote
        try Task.checkCancellation()
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let response = response as? HTTPURLResponse else { throw MemoryEmbeddingError.invalidResponse }
            guard (200..<300).contains(response.statusCode) else { throw MemoryEmbeddingError.http(response.statusCode) }
            guard response.expectedContentLength <= maxBodyBytes else { throw MemoryEmbeddingError.responseTooLarge }
            var data = Data()
            data.reserveCapacity(max(0, Int(response.expectedContentLength)))
            for try await byte in bytes {
                guard data.count < maxBodyBytes else { throw MemoryEmbeddingError.responseTooLarge }
                if data.count.isMultiple(of: 8192) { try Task.checkCancellation() }
                data.append(byte)
            }
            try Task.checkCancellation()
            let vectors = try decode(data, count: texts.count, service: service)
            try Task.checkCancellation()
            return vectors
        } catch let error as MemoryEmbeddingError {
            throw error
        } catch {
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            if (error as? URLError)?.code == .timedOut { throw MemoryEmbeddingError.timeout }
            throw MemoryEmbeddingError.connectionFailed
        }
    }

    private struct Response: Decodable {
        struct Row: Decodable {
            let index: Int
            let embedding: [Float]
        }
        struct ProviderError: Decodable {}
        let error: ProviderError?
        let model: String
        let data: [Row]
    }

    static func decode(_ data: Data, count: Int, service: MemoryEmbeddingService) throws -> [[Float]] {
        guard data.count <= maxBodyBytes else { throw MemoryEmbeddingError.responseTooLarge }
        guard let result = try? JSONDecoder().decode(Response.self, from: data),
              result.error == nil, result.data.count == count else { throw MemoryEmbeddingError.invalidResponse }
        guard result.model.utf8.elementsEqual(service.model.utf8) else { throw MemoryEmbeddingError.wrongModel }

        // An API may finish rows out of order. Reject duplicates and gaps
        // before returning a batch, so no vector can land on the wrong source.
        var vectors = [[Float]](repeating: [], count: count)
        for row in result.data {
            guard vectors.indices.contains(row.index), vectors[row.index].isEmpty else {
                throw MemoryEmbeddingError.invalidResponse
            }
            vectors[row.index] = try MemoryEmbedder.normalized(row.embedding, dimension: service.dimension)
        }
        return vectors
    }
}
