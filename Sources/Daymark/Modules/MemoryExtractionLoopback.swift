#if DEBUG
import DaymarkCore
import Foundation
import Network

/// A private, single-use endpoint for the hidden Memory interaction check.
/// Bind a new IPv4 loopback socket here. No endpoint, credentials, model or
/// account are configurable through the environment or a saved profile.
@MainActor
final class MemoryExtractionLoopback {
    private let listener: NWListener
    private var active: NWConnection?
    private var expected: Data?
    private(set) var connections = 0
    private(set) var matched = false

    init() throws {
        let options = NWParameters.tcp
        options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: options)
    }

    func start() async throws -> String {
        listener.newConnectionHandler = { [weak self] connection in
            Task { @MainActor in
                guard let self else { connection.cancel(); return }
                self.accept(connection)
            }
        }
        listener.start(queue: .main)
        for _ in 0..<100 {
            try Task.checkCancellation()
            switch listener.state {
            case .ready:
                guard let port = listener.port, port.rawValue > 0 else { break }
                return "http://127.0.0.1:\(port.rawValue)/v1"
            case .failed, .cancelled:
                throw DaymarkError("Could not bind the private extraction test listener.")
            default: break
            }
            try await Task.sleep(for: .milliseconds(40))
        }
        throw DaymarkError("The extraction test listener did not start.")
    }

    func allow(_ request: MemoryExtraction.Request) throws {
        guard let port = listener.port, case .ready = listener.state, expected == nil,
              request.profile.provider == .llamaCpp, !request.profile.hasKey,
              request.profile.model == "sample-reader",
              request.destination == "http://127.0.0.1:\(port.rawValue)/v1/chat/completions",
              request.passages.count == 2, request.message.contains("Mira"), request.message.contains("전시장"),
              !["PRIVATE_UNSELECTED", "Harbor Museum planning meeting", "KITE", "site map"]
                    .contains(where: request.message.contains) else {
            throw DaymarkError("Unexpected destination, model, selection or message in the extraction check.")
        }
        expected = Data(request.payload.utf8)
    }

    private var answerID: Int?
    func allow(_ request: MemoryAnswer.Request) throws {
        guard let port = listener.port, case .ready = listener.state, expected == nil,
              request.profile.provider == .llamaCpp, !request.profile.hasKey,
              request.profile.model == "sample-reader",
              request.destination == "http://127.0.0.1:\(port.rawValue)/v1/chat/completions",
              request.sources.count == 1, let first = request.sources.first,
              first.excerpt == "Min confirmed the new meeting room is the East Gallery.",
              !["Spare signs", "Harbor Museum planning meeting", "West Wing"]
                    .contains(where: request.message.contains) else {
            throw DaymarkError("Unexpected destination or passages for the question check.")
        }
        answerID = first.id
        expected = Data(request.payload.utf8)
    }

    func stop() {
        active?.cancel()
        listener.cancel()
    }

    private func accept(_ connection: NWConnection) {
        connections += 1
        guard connections == 1, expected != nil,
              case .hostPort(let remote, _) = connection.endpoint,
              remote == NWEndpoint.Host("127.0.0.1") else { connection.cancel(); return }
        active = connection
        connection.start(queue: .main)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self, let data, !data.isEmpty, error == nil,
                      buffer.count + data.count <= 32_768 else { connection.cancel(); return }
                let bytes = buffer + data
                if let split = bytes.range(of: Data("\r\n\r\n".utf8)), let expected = self.expected {
                    let header = String(decoding: bytes[..<split.lowerBound], as: UTF8.self).lowercased()
                    let body = bytes[split.upperBound...]
                    guard header.hasPrefix("post /v1/chat/completions http/1."),
                          !header.contains("authorization:"), !header.contains("x-api-key:"),
                          body.count <= expected.count else { connection.cancel(); return }
                    if body.count == expected.count {
                        guard body.elementsEqual(expected), let response = try? self.response() else {
                            connection.cancel()
                            return
                        }
                        self.matched = true
                        connection.send(content: response, completion: .contentProcessed { _ in connection.cancel() })
                        return
                    }
                }
                if done { connection.cancel() }
                else { self.read(connection, buffer: bytes) }
            }
        }
    }

    private func response() throws -> Data {
        var reply = """
        {"relationships":[
          {"passage":1,"subject":"Harbor exhibit","object":"Mira","predicate":"has_owner",
           "category":"decision","quote":"Mira will now lead the Harbor exhibit.","negated":false},
          {"passage":2,"subject":"전시장","object":"입구","predicate":"part_of",
           "category":"semantic","quote":"전시장 입구의 안내 표지판을 옮기기로 했다.","negated":false},
          {"passage":2,"subject":"Private","object":"Reply","predicate":"depends_on",
           "category":"semantic","quote":"PRIVATE_REPLY","negated":false}
        ]}
        """
        if let id = answerID {
            reply = """
            {"points":[
              {"text":"The meeting is in the East Gallery.","citations":[{"source":\(id),"quote":"new meeting room is the East Gallery"}]},
              {"text":"Meet at noon.","citations":[{"source":\(id),"quote":"at noon"}]}
            ]}
            """
        }
        let data = try JSONSerialization.data(withJSONObject: [
            "model": "PRIVATE_METADATA",
            "choices": [["message": ["role": "assistant", "content": reply]]],
            "usage": ["prompt_tokens": 733, "completion_tokens": 127]
        ])
        let header = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        return Data(header.utf8) + data
    }
}
#endif
