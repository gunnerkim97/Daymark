import XCTest
@testable import DaymarkCore

final class LocalQwenTests: XCTestCase {
    private func temporary() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testLocalModelNeverSharesServerVectorsOrRequiresACredential() throws {
        let server = MemoryEmbeddingSettings(provider: .server, service: .qwen3)
        var local = server
        local.provider = .localQwen
        XCTAssertNotEqual(local.identity, server.identity)
        XCTAssertEqual(local.dimension, 1024)
        XCTAssertTrue(local.enabled)
        XCTAssertTrue(local.accepts("월요일 회의"))
        XCTAssertTrue(local.accepts("Monday meeting"))
        XCTAssertFalse(local.accepts("  "))
        XCTAssertFalse(local.isLoopback)
        XCTAssertFalse(local.usesNetwork)
        let namespace = local.identity
        local.service = .multilingualE5
        try local.validate(profiles: [])
        XCTAssertEqual(local.identity, namespace)
        XCTAssertEqual(local.dimension, 1024)
        XCTAssertTrue(local.identity.contains(LocalQwen.digest))
        let data = try Database.encoder().encode(local)
        XCTAssertEqual(try Database.decoder().decode(MemoryEmbeddingSettings.self, from: data), local)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("Application Support"))
        XCTAssertFalse(text.contains("DaymarkVector"))
        XCTAssertFalse(text.contains(".gguf"))
    }

    func testOnlyHTTPSModelHostsWithoutCredentialsCanRedirect() throws {
        for value in ["https://huggingface.co/resolve", "https://cas-bridge.xethub.hf.co/file?signature=abc",
                      "https://cdn-lfs.huggingface.co:443/file"] {
            XCTAssertTrue(QwenTransfer.permitted(try XCTUnwrap(URL(string: value))))
        }
        for value in ["http://huggingface.co/a", "file:///tmp/notes", "https://fauxhf.co/f",
                      "https://hf.co.example.net/", "https://hf.co:1234/a", "https://a@hf.co/",
                      "https://token:secret@huggingface.co/a", "https://hf.co/f#private",
                      "https://127.0.0.1/", "https://huggingface.co@localhost/"] {
            XCTAssertFalse(QwenTransfer.permitted(try XCTUnwrap(URL(string: value))))
        }
        let policy = QwenTransfer.configuration()
        XCTAssertNil(policy.urlCache)
        XCTAssertNil(policy.httpCookieStorage)
        XCTAssertNil(policy.urlCredentialStorage)
        XCTAssertFalse(policy.httpShouldSetCookies)
        XCTAssertTrue(QwenTransfer.permitted(LocalQwen.remote))
        XCTAssertTrue(LocalQwen.remote.path.contains(LocalQwen.revision))
    }

    func testRejectsUnverifiedFilesBeforePublishingOrRemovingAnotherFile() throws {
        let root = try temporary()
        let store = QwenFiles(directory: root.appendingPathComponent("Copies"))
        let file = root.appendingPathComponent("wrong.gguf")
        try Data("Wrong model".utf8).write(to: file)
        XCTAssertThrowsError(try store.install(from: file, progress: { _ in XCTFail("Read unexpected content") }))
        XCTAssertThrowsError(try store.install(from: LocalQwen.remote, progress: { _ in XCTFail("Unexpected transfer") }))
        XCTAssertEqual(store.status, .notInstalled)
        XCTAssertThrowsError(try store.remove())
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: file, to: store.model)
        XCTAssertEqual(store.status, .damaged)
        XCTAssertThrowsError(try store.remove())
        XCTAssertEqual(try Data(contentsOf: file), try Data(contentsOf: store.model))
    }

    func testNeitherInstallerNorRemovalFollowsALink() throws {
        let root = try temporary()
        let store = QwenFiles(directory: root.appendingPathComponent("Copies"))
        let manager = FileManager.default
        let target = root.appendingPathComponent("Elsewhere")
        try manager.createDirectory(at: target, withIntermediateDirectories: false)
        let file = target.appendingPathComponent(LocalQwen.fileName)
        try Data("Private data".utf8).write(to: file)
        try manager.createSymbolicLink(at: store.directory, withDestinationURL: target)
        XCTAssertThrowsError(try store.remove())
        try manager.removeItem(at: store.directory)
        try manager.createDirectory(at: store.directory, withIntermediateDirectories: false)
        try manager.createSymbolicLink(at: store.model, withDestinationURL: file)
        XCTAssertThrowsError(try store.install(from: store.model, progress: { _ in XCTFail("Unexpected copy") }))
        XCTAssertEqual(store.status, .damaged)
        XCTAssertThrowsError(try store.remove())
        XCTAssertEqual(try Data(contentsOf: file), Data("Private data".utf8))
    }

    func testMissingLocalModelKeepsSearchAndEvidenceAvailable() async throws {
        // A tool build has no bundled helper and never inspects a model folder.
        guard LocalQwen.helperURL == nil else { return }
        let root = try temporary()
        let db = try Database(url: root.appendingPathComponent("Example.sqlite"))
        let service = MemoryService(database: db)
        var policy = MemoryPolicy()
        policy.enabled = true
        policy.providers = [.library]
        policy.embedding = .init(provider: .localQwen)
        try service.configure(policy)
        let note = Note(title: "Stationery", body: "Studio uses Linden.")
        try db.save(note)
        let batch = try XCTUnwrap(service.prepareVectors())
        XCTAssertFalse(batch.requiresReview)
        do {
            _ = try await service.embed(batch)
            XCTFail("Unpackaged client must not start an executable")
        } catch { XCTAssertEqual(error as? LocalQwenError, .unavailable) }
        let reply = try await service.retrieve(.init("Linden"))
        XCTAssertEqual(reply.facts.first?.evidence.first?.source.id, note.id)
        XCTAssertNil(reply.receipt.model)
        XCTAssertTrue(reply.receipt.fallback != nil)
        XCTAssertEqual(try service.stats().vectors, 0)
        XCTAssertTrue(try service.prepareVectors() != nil)
    }

    func testSimultaneousClientsReleaseTheirLeaseAndIgnoreSymlinks() throws {
        let directory = try temporary()
        let note = directory.appendingPathComponent("note")
        let text = Data("Do not touch".utf8)
        try text.write(to: note)
        let link = directory.appendingPathComponent(".qwen-0.lock")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: note)
        XCTAssertThrowsError(try QwenLease(in: directory, limit: 1))
        do {
            let first = try QwenLease(in: directory, limit: 2)
            defer { withExtendedLifetime(first) {} }
            XCTAssertThrowsError(try QwenLease(in: directory, limit: 2))
        }
        _ = try QwenLease(in: directory, limit: 2)
        XCTAssertEqual(try Data(contentsOf: note), text)
    }

    func testEmbeddingBoundsAreCheckedBeforeModelLaunch() async throws {
        let engine = MemoryEmbedder(settings: .init(provider: .localQwen))
        do {
            _ = try await engine.embed([String(repeating: "글", count: 684)], use: .passage)
            XCTFail("An oversize UTF-8 passage reached the helper")
        } catch { XCTAssertEqual(error as? MemoryEmbeddingError, .invalidText(index: 0)) }
        do {
            _ = try await engine.embed(Array(repeating: "안녕", count: 33), use: .query)
            XCTFail("An oversize batch reached the helper")
        } catch { XCTAssertEqual(error as? MemoryEmbeddingError, .invalidBatch) }
    }
}
