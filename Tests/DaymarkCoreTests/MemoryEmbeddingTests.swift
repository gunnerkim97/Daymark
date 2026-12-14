import XCTest
import NaturalLanguage
@testable import DaymarkCore

private struct EmbeddingTestKeys: AgentSecrets {
    let value: String?
    func read(_ profile: AgentProfile) throws -> String? { value }
    func set(_ key: String?, for profile: AgentProfile) throws { XCTFail("Unexpected credential write") }
}

final class MemoryEmbeddingTests: XCTestCase {
    func testDefaultsAndStableCacheNamespaces() throws {
        let apple = MemoryEmbeddingSettings()
        XCTAssertTrue(apple.enabled)
        XCTAssertFalse(apple.usesNetwork)
        XCTAssertFalse(apple.isLoopback)
        XCTAssertEqual(apple.provider, .appleEnglish)
        XCTAssertEqual(apple.identity, MemoryEmbeddingSettings().identity)

        let korean = MemoryEmbeddingSettings(provider: .appleKorean)
        let off = MemoryEmbeddingSettings(provider: .off)
        let server = MemoryEmbeddingSettings(provider: .server)
        XCTAssertFalse(off.enabled)
        XCTAssertFalse(off.accepts("Text"))
        XCTAssertTrue(server.isLoopback)
        XCTAssertTrue(server.usesNetwork)
        XCTAssertEqual(server.dimension, 384)
        XCTAssertEqual(Set([off.identity, server.identity, apple.identity, korean.identity]).count, 4)

        let encoded = try JSONEncoder().encode(server)
        let decoded = try JSONDecoder().decode(MemoryEmbeddingSettings.self, from: encoded)
        XCTAssertEqual(server, decoded)
        XCTAssertEqual(server.identity, decoded.identity)
        XCTAssertFalse(server.identity.contains(server.service.endpoint))

        let changes: [(inout MemoryEmbeddingService) -> Void] = [
            { $0.endpoint = "http://127.0.0.1:8080/v1" }, { $0.model = "different" },
            { $0.revision = "new-weights" }, { $0.dimension = 512 },
            { $0.template = .plain }, { $0.pooling = .cls }
        ]
        for mutate in changes {
            var changed = server
            mutate(&changed.service)
            XCTAssertNotEqual(changed.identity, server.identity)
            changed.provider = .appleEnglish
            XCTAssertEqual(changed.identity, apple.identity)
        }
    }

    func testScriptGuardKeepsSpacesSeparate() {
        let latin = MemoryEmbeddingSettings(provider: .appleEnglish)
        let korean = MemoryEmbeddingSettings(provider: .appleKorean)
        let server = MemoryEmbeddingSettings(provider: .server)
        for text in ["English notes", "Café 3", "Résumé 🗂️", "Seoul — Day 4"] {
            XCTAssertTrue(latin.accepts(text))
            XCTAssertFalse(korean.accepts(text))
        }
        for text in ["노트", "Daymark 개발 회의", "韓國 역사", "질문 3 / QA"] {
            XCTAssertFalse(latin.accepts(text))
            XCTAssertTrue(korean.accepts(text))
        }
        for text in ["🚀", "123", "東京", "プレゼン", "한글 プログラム", "الكتاب", "Москва"] {
            XCTAssertFalse(latin.accepts(text))
            XCTAssertFalse(korean.accepts(text))
            XCTAssertTrue(server.accepts(text))
        }
        XCTAssertFalse(server.accepts("   \n  "))
    }

    func testRejectsIncompatibleBatchesBeforeInference() async throws {
        func expect(_ error: MemoryEmbeddingError, _ texts: [String], use: MemoryEmbeddingUse = .passage,
                    provider: MemoryEmbeddingProvider = .appleEnglish) async {
            do {
                _ = try await MemoryEmbedder(settings: .init(provider: provider)).embed(texts, use: use)
                XCTFail("Unexpected acceptance")
            } catch let failure { XCTAssertEqual(failure as? MemoryEmbeddingError, error) }
        }
        await expect(.disabled, ["text"], provider: .off)
        await expect(.invalidBatch, Array(repeating: "text", count: 33))
        await expect(.invalidText(index: 0), [" \n "])
        await expect(.invalidText(index: 1), ["title", String(repeating: "a", count: 2049)])
        await expect(.invalidText(index: 0), [String(repeating: "한", count: 1366)], use: .query, provider: .appleKorean)
        await expect(.unsupportedLanguage(index: 1), ["notes", "회의록"])
        await expect(.unsupportedLanguage(index: 0), ["notes"], provider: .appleKorean)
        let empty = try await MemoryEmbedder(settings: .init()).embed([], use: .query)
        XCTAssertTrue(empty.isEmpty)
    }

    func testCancellationIsPropagated() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MemoryEmbedder(settings: .init()).embed(["Cancel me"], use: .query)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled requests must stop")
        } catch { XCTAssertTrue(error is CancellationError) }
    }

    func testLoopbackAndHTTPSAddresses() throws {
        for address in ["http://127.0.0.1:8080/v1", "http://localhost:8000/v1/", "http://[::1]:9000/v1"] {
            var settings = MemoryEmbeddingSettings(provider: .server)
            settings.service.endpoint = address
            try settings.validate()
            XCTAssertTrue(settings.isLoopback)
            XCTAssertTrue(settings.usesNetwork)
            let endpoint = try EmbeddingEndpoint(address)
            XCTAssertEqual(endpoint.url.path, "/v1/embeddings")
            XCTAssertNotEqual(endpoint.url.host, "localhost")
        }
        var remote = MemoryEmbeddingSettings(provider: .server)
        remote.service.endpoint = "https://example.invalid/api/v1"
        try remote.validate()
        XCTAssertFalse(remote.isLoopback)
        XCTAssertTrue(remote.usesNetwork)
        for address in ["https://key@example.invalid/v1", "http://example.invalid/v1",
                        "http://127.0.0.1.evil.invalid/v1", "http://localhost.example.invalid/v1",
                        "http://localhost@evil.invalid/v1", "http://127.0.0.1:0", "https://example.invalid:77777",
                        "https://example.invalid/v1?key=private", "http://localhost:8080/v1#token",
                        "https://example.invalid/v1;secret=private", "http://127.0.0.1/v1/EMBEDDINGS",
                        "https://example.invalid/v1/embeddings", "https://example.invalid/v1/../v2",
                        "http://127.0.0.1\\@example.invalid", "https://example.invalid/%2e%2e/api",
                        "file:///private/file", "ftp://localhost", "localhost", ""] {
            XCTAssertThrowsError(try EmbeddingEndpoint(address), address)
            remote.service.endpoint = address
            XCTAssertThrowsError(try JSONEncoder().encode(remote))
        }
    }

    func testServerRequiresModelRevisionAndValidWidth() throws {
        var draft = MemoryEmbeddingSettings(provider: .server)
        draft.service.model = ""
        XCTAssertThrowsError(try draft.validate())
        draft.service.model = "model"
        for bad in ["", "  ", "r 2", String(repeating: "v", count: 241), "rev\n"] {
            draft.service.revision = bad
            XCTAssertThrowsError(try draft.validate())
        }
        draft.service.revision = "v2"
        for bad in [0, -1, 4097] {
            draft.service.dimension = bad
            XCTAssertThrowsError(try draft.validate())
        }
        draft.service.dimension = 4096
        try draft.validate()
    }

    func testOpenAIPayloadAndE5Prefix() throws {
        var service = MemoryEmbeddingService.multilingualE5
        let texts = ["회의 결정", "Review\nmeeting"]
        func payload(_ use: MemoryEmbeddingUse) throws -> [String: Any] {
            let request = try EmbeddingTransport.request(texts, use: use, service: service,
                                                         secrets: EmbeddingTestKeys(value: nil))
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/v1/embeddings")
            XCTAssertFalse(request.httpShouldHandleCookies)
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            let body = try XCTUnwrap(request.httpBody)
            let result = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(Set(result.keys), Set(["model", "input", "encoding_format"]))
            XCTAssertEqual(result["model"] as? String, service.model)
            XCTAssertEqual(result["encoding_format"] as? String, "float")
            return result
        }
        XCTAssertEqual(try payload(.query)["input"] as? [String], texts.map { "query: " + $0 })
        XCTAssertEqual(try payload(.passage)["input"] as? [String], texts.map { "passage: " + $0 })
        service.template = .plain
        XCTAssertEqual(try payload(.passage)["input"] as? [String], texts)
        service = .qwen3
        XCTAssertEqual(try payload(.passage)["input"] as? [String], texts)
        let prepared = try XCTUnwrap(try payload(.query)["input"] as? [String])
        XCTAssertTrue(prepared[0].hasPrefix("Instruct: "))
        XCTAssertTrue(prepared[0].hasSuffix("\nQuery:회의 결정"))
    }

    func testKeychainReferenceIsBoundToConnectionWithoutPersistingKey() throws {
        var profile = AgentProfile(provider: .compatible, model: "model", endpoint: "https://example.invalid/v1")
        var settings = MemoryEmbeddingSettings(provider: .server)
        XCTAssertThrowsError(try settings.service.useCredential(from: profile))
        profile.hasKey = true
        settings.service.endpoint = profile.endpoint
        let anonymous = settings.identity
        try settings.service.useCredential(from: profile)
        XCTAssertNotEqual(settings.identity, anonymous)
        XCTAssertEqual(settings.service.credentialProfileID, profile.id)
        try settings.validate(profiles: [profile])
        XCTAssertThrowsError(try settings.validate(profiles: []))

        func request(_ key: String?) throws -> URLRequest {
            try EmbeddingTransport.request(["text"], use: .query, service: settings.service,
                                           secrets: EmbeddingTestKeys(value: key))
        }
        let sentinel = "fixture-only-key"
        let valid = try request(sentinel)
        XCTAssertEqual(valid.value(forHTTPHeaderField: "Authorization"), "Bearer " + sentinel)
        let saved = try JSONEncoder().encode(settings)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains(sentinel))
        XCTAssertFalse(String(decoding: try XCTUnwrap(valid.httpBody), as: UTF8.self).contains(sentinel))
        XCTAssertThrowsError(try request(nil))
        XCTAssertThrowsError(try request("key\nsecond-line"))
        settings.service.endpoint = "https://changed.invalid/v1"
        XCTAssertThrowsError(try request(sentinel))
        XCTAssertThrowsError(try settings.validate(profiles: [profile]))
        try settings.service.useCredential(from: nil)
        XCTAssertNil(try request(sentinel).value(forHTTPHeaderField: "Authorization"))

        profile.provider = .codex
        XCTAssertThrowsError(try settings.service.useCredential(from: profile))
    }

    func testResponseOrderingSizeAndCorruption() throws {
        let service = MemoryEmbeddingService(endpoint: "https://example.invalid/v1", model: "m", revision: "r", dimension: 2)
        func decode(_ rows: String, count: Int = 1, model: String = "m") throws -> [[Float]] {
            let json = #"{"model":"\#(model)","data":[\#(rows)]}"#
            return try EmbeddingTransport.decode(Data(json.utf8), count: count, service: service)
        }
        let first = #"{"index":0,"embedding":[3,4]}"#
        let second = #"{"index":1,"embedding":[0,-2]}"#
        let ordered = try decode(second + "," + first, count: 2)
        XCTAssertEqual(ordered, [[0.6, 0.8], [0, -1]])
        XCTAssertThrowsError(try decode(first, model: "other")) { error in
            XCTAssertEqual(error as? MemoryEmbeddingError, .wrongModel)
        }
        XCTAssertThrowsError(try decode(first, count: 2))
        XCTAssertThrowsError(try decode(first + "," + first, count: 2))
        XCTAssertThrowsError(try decode(second))
        for row in [#"{"index":-1,"embedding":[3,4]}"#, #"{"index":0,"embedding":[0,0]}"#,
                    #"{"index":0,"embedding":[1]}"#, #"{"index":0,"embedding":[1,2,3]}"#,
                    #"{"index":0,"embedding":["1",1]}"#, #"{"index":0,"embedding":[true,0]}"#,
                    #"{"index":0,"embedding":[1e999,1]}"#, #"{"embedding":[1,2]}"#, "null", ""] {
            XCTAssertThrowsError(try decode(row))
        }
        let partial = #"{"model":"m","error":{"message":"PRIVATE"},"data":[\#(first)]}"#
        XCTAssertThrowsError(try EmbeddingTransport.decode(Data(partial.utf8), count: 1, service: service)) { error in
            XCTAssertEqual(error as? MemoryEmbeddingError, .invalidResponse)
            XCTAssertFalse(error.localizedDescription.contains("PRIVATE"))
        }
        let oversized = Data(repeating: 0, count: 4 * 1024 * 1024 + 1)
        XCTAssertThrowsError(try EmbeddingTransport.decode(oversized, count: 1, service: service)) { error in
            XCTAssertEqual(error as? MemoryEmbeddingError, .responseTooLarge)
        }
    }

    func testNormalizationHandlesExtremeFloatValues() throws {
        for bad: Float in [.nan, .infinity, -.infinity] {
            XCTAssertThrowsError(try MemoryEmbedder.normalized([1, bad], dimension: 2))
        }
        for value: Float in [.leastNormalMagnitude, .greatestFiniteMagnitude] {
            let unit = try MemoryEmbedder.normalized([value, value], dimension: 2)
            XCTAssertEqual(Double(unit[0]), 0.5.squareRoot(), accuracy: 1e-6)
            XCTAssertEqual(unit[0], unit[1])
        }
    }

    func testInstalledAppleAssetsOrExplicitOfflineError() async throws {
        let examples: [(MemoryEmbeddingProvider, NLLanguage, String, String)] = [
            (.appleEnglish, .english, "The ferry leaves the port", "Baking bread in the oven"),
            (.appleKorean, .korean, "항구에서 배가 출발한다", "오븐에서 빵을 굽는다")
        ]
        for (provider, language, text, other) in examples {
            let settings = MemoryEmbeddingSettings(provider: provider)
            let embedder = MemoryEmbedder(settings: settings)
            guard let model = NLContextualEmbedding(language: language), model.hasAvailableAssets else {
                do {
                    _ = try await embedder.embed([text], use: .passage)
                    XCTFail("Missing assets must fail offline")
                } catch { XCTAssertEqual(error as? MemoryEmbeddingError, .missingAssets) }
                continue
            }
            let status = await settings.appleModelStatus()
            XCTAssertTrue(status?.installed == true)
            XCTAssertEqual(status?.tokenLimit, model.maximumSequenceLength)
            XCTAssertEqual(status?.revision, model.revision)
            XCTAssertTrue(settings.identity.contains(model.modelIdentifier))
            XCTAssertEqual(settings.dimension, model.dimension)
            let documents = try await embedder.embed([text, other, text], use: .passage)
            let queries = try await embedder.embed([text, String(repeating: text + " ", count: 100)], use: .query)
            XCTAssertEqual(documents.count, 3)
            XCTAssertEqual(queries.count, 2)
            for vector in documents + queries {
                XCTAssertEqual(vector.count, model.dimension)
                let length = vector.reduce(0.0) { $0 + Double($1) * Double($1) }
                XCTAssertEqual(length, 1.0, accuracy: 1e-5)
            }
            func score(_ row: Int) -> Double {
                zip(queries[0], documents[row]).reduce(0.0) { $0 + Double($1.0) * Double($1.1) }
            }
            XCTAssertGreaterThan(score(0), score(1))
            XCTAssertGreaterThan(score(2), score(1))
        }
    }
}
