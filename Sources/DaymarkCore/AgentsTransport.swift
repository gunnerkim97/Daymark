import Foundation

/// Never follow a redirect with an agent prompt or an authorization header.
private final class AgentSessionPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct AgentTransport: AgentTransporting {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForResource = 600
        return URLSession(configuration: configuration, delegate: AgentSessionPolicy(), delegateQueue: nil)
    }()

    func send(profile: AgentProfile, key: String?, message: String,
              progress: @escaping @Sendable (String) -> Void) async throws -> AgentResponse {
        if profile.provider.isCLI {
            return try await AgentCLI.run(profile: profile, message: message, progress: progress)
        }
        try profile.validate()
        let request = try Self.request(profile: profile, key: key, message: message)
        progress("Waiting for \(profile.modelLabel) to respond")
        do {
            let (bytes, response) = try await Self.session.bytes(for: request)
            try Self.check(response)
            var result = AgentStream(provider: profile.provider)
            var count = 0
            var published = false
            var buffer = ""
            let streaming = response.mimeType == "text/event-stream"
            for try await line in bytes.lines {
                try Task.checkCancellation()
                count += line.utf8.count
                guard count <= 8_388_608 else { throw DaymarkError("The provider response was too large.") }
                if line.hasPrefix("data:") {
                    let payload = String(line.dropFirst(5)).agentTrimmed
                    if payload == "[DONE]" { break }
                    if !payload.isEmpty { try result.read(Data(payload.utf8)) }
                    if !published, result.text.contains("\n") {
                        let summary = String(result.text.split(whereSeparator: \.isNewline).first ?? "").agentLine()
                        if !summary.isEmpty { progress(summary); published = true }
                    }
                } else if !streaming {
                    buffer += line
                }
            }
            if !buffer.isEmpty && result.text.isEmpty { try result.read(Data(buffer.utf8)) }
            return try result.response()
        } catch let error as URLError {
            throw Self.describe(error)
        }
    }

    static func discover(profile: AgentProfile, key: String?) async throws -> [String] {
        let request = try request(profile: profile, key: key, message: nil)
        do {
            let (bytes, response) = try await session.bytes(for: request)
            try check(response)
            var data = Data()
            for try await byte in bytes {
                guard data.count < 4_194_304 else { throw DaymarkError("The model list was too large.") }
                data.append(byte)
            }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rows = json["data"] as? [[String: Any]] else {
                throw DaymarkError("This server does not list model IDs. Enter one manually.")
            }
            let models = Set(rows.compactMap { $0["id"] as? String }.filter { !$0.isEmpty && $0.count <= 240 })
            guard !models.isEmpty else { throw DaymarkError("No models found. Load a text model on the server and try again.") }
            return models.sorted()
        } catch let error as URLError {
            throw describe(error)
        }
    }

    static func request(profile: AgentProfile, key: String?, message: String?) throws -> URLRequest {
        let base = try profile.validatedEndpoint()
        let anthropic = profile.provider == .anthropic
        let route = message == nil ? "models" : (anthropic ? "messages" : "chat/completions")
        var request = URLRequest(url: base.appendingPathComponent(route), timeoutInterval: message == nil ? 15 : 300)
        if let key, !key.isEmpty {
            if anthropic { request.setValue(key, forHTTPHeaderField: "x-api-key") }
            else { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        }
        if anthropic { request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version") }
        guard let message else { return request }
        // Native cloud streams provide a final usage frame. Some compatible servers only
        // meter complete, non-streamed replies or reject stream_options outright.
        let stream = profile.provider == .openAI || anthropic
        var payload: [String: Any] = [
            "model": profile.model, "messages": [["role": "user", "content": message]], "stream": stream
        ]
        if anthropic { payload["max_tokens"] = 4096 }
        if profile.provider == .openAI {
            payload["stream_options"] = ["include_usage": true]
            payload["max_completion_tokens"] = 8192
            payload["store"] = false
        }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return request
    }

    static func check(_ raw: URLResponse) throws {
        guard let response = raw as? HTTPURLResponse else { throw DaymarkError("Expected an HTTP response.") }
        switch response.statusCode {
        case 200..<300: return
        case 300..<400: throw DaymarkError("The provider redirected the request. Enter its final API address directly.")
        case 401, 403: throw DaymarkError("The provider rejected this key. Check the connection and model access.")
        case 404: throw DaymarkError("Model or endpoint not found. Check the base URL and model ID.")
        case 429: throw DaymarkError("The provider reached a limit. Check your account or retry later.")
        case 400, 413, 422: throw DaymarkError("The provider rejected this request. Check the model and try less context.")
        default: throw DaymarkError("The provider returned HTTP \(response.statusCode). Check its availability.")
        }
    }

    private static func describe(_ error: URLError) -> Error {
        switch error.code {
        case .cancelled: return CancellationError()
        case .cannotConnectToHost, .cannotFindHost: return DaymarkError("Server unavailable. Check the address and start the model server.")
        case .timedOut: return DaymarkError("The provider timed out. Check the model server and try again.")
        default: return DaymarkError("Connection failed. \(error.localizedDescription)")
        }
    }
}

/// State is local to one response. No reasoning, tool input or raw diagnostics enter the activity feed.
struct AgentStream {
    let provider: AgentProvider
    var text = ""
    var model = ""
    var usage = AgentUsage()
    var didFinish = false
    var receivedDelta = false
    var hitLimit = false
    private var uncached: Int?

    init(provider: AgentProvider) { self.provider = provider }

    mutating func read(_ data: Data) throws {
        guard let row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DaymarkError("The provider did not return a valid JSON response.")
        }
        guard row["error"] == nil || row["error"] is NSNull else {
            throw DaymarkError("The provider reported an error. Check its model and account settings.")
        }
        if provider == .anthropic {
            if let msg = row["message"] as? [String: Any] {
                model = msg["model"] as? String ?? model
                readUsage(msg["usage"])
            }
            if let content = row["content"] as? [[String: Any]] {
                text += content.filter { $0["type"] as? String == "text" }
                    .compactMap { $0["text"] as? String }.joined(separator: "\n")
            }
            if let delta = row["delta"] as? [String: Any] {
                receivedDelta = true
                if delta["type"] as? String == "text_delta" { text += delta["text"] as? String ?? "" }
                if delta["stop_reason"] as? String == "max_tokens" { hitLimit = true }
            }
            if row["type"] as? String == "message_stop" { didFinish = true }
        } else if let choice = (row["choices"] as? [[String: Any]])?.first {
            if let delta = choice["delta"] as? [String: Any] {
                receivedDelta = true
                text += delta["content"] as? String ?? ""
            }
            if let message = choice["message"] as? [String: Any] {
                text = message["content"] as? String ?? ""
            }
            if let reason = choice["finish_reason"] as? String {
                didFinish = true
                if reason == "length" { hitLimit = true }
            }
        }
        model = row["model"] as? String ?? model
        readUsage(row["usage"])
    }

    mutating func readUsage(_ input: Any?) {
        guard let fields = input as? [String: Any] else { return }
        if provider == .anthropic || provider == .claude {
            uncached = fields["input_tokens"] as? Int ?? uncached
            usage.cachedInputTokens = fields["cache_read_input_tokens"] as? Int ?? usage.cachedInputTokens
            usage.cacheWriteTokens = fields["cache_creation_input_tokens"] as? Int ?? usage.cacheWriteTokens
            if let uncached {
                let values = [uncached, usage.cachedInputTokens ?? 0, usage.cacheWriteTokens ?? 0]
                if values.allSatisfy({ (0...1_000_000_000_000).contains($0) }) {
                    usage.inputTokens = values.reduce(0, +)
                }
            }
            usage.outputTokens = fields["output_tokens"] as? Int ?? usage.outputTokens
        } else {
            usage.inputTokens = fields["prompt_tokens"] as? Int ?? fields["input_tokens"] as? Int
            usage.outputTokens = fields["completion_tokens"] as? Int ?? fields["output_tokens"] as? Int
            let details = fields["prompt_tokens_details"] as? [String: Any]
            usage.cachedInputTokens = details?["cached_tokens"] as? Int ?? fields["cached_input_tokens"] as? Int
        }
    }

    func response() throws -> AgentResponse {
        if receivedDelta && !didFinish { throw DaymarkError("The provider disconnected before it finished the answer.") }
        var answer = text.agentTrimmed
        if answer.hasPrefix("<think>") {
            guard let close = answer.range(of: "</think>") else {
                throw DaymarkError("The model returned reasoning without a final answer.")
            }
            answer = String(answer[close.upperBound...]).agentTrimmed
        }
        if hitLimit && !answer.isEmpty { answer += "\n\n[The model reached its output limit.]" }
        return AgentResponse(text: answer, model: model, usage: usage)
    }
}
