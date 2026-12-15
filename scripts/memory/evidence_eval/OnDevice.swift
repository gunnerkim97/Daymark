// One unmodified prompt per request. A new session prevents the next
// answer or reviewer from inheriting a preceding case's conversation.
import Foundation
import FoundationModels

@main struct OnDevice {
    struct Request: Decodable { let prompt: String }
    struct Result: Encodable {
        var answer: String?
        var error: String?
        var elapsedMS: Int?
        var promptTokens: Int?
        var outputTokens: Int?
    }

    static func issue(_ error: Error) -> String {
        guard let error = error as? LanguageModelSession.GenerationError else { return "framework" }
        switch error {
        case .refusal: return "modelRefusal"
        case .guardrailViolation: return "guardrail"
        case .unsupportedLanguageOrLocale: return "unsupportedLanguage"
        case .exceededContextWindowSize: return "contextLimit"
        case .rateLimited: return "rateLimited"
        case .assetsUnavailable: return "assetsUnavailable"
        case .unsupportedGuide: return "unsupportedGuide"
        case .decodingFailure: return "decodingFailure"
        case .concurrentRequests: return "concurrentRequests"
        @unknown default: return "other"
        }
    }

    static func answer(_ line: String) async -> Result {
        guard let request = try? JSONDecoder().decode(Request.self, from: Data(line.utf8)),
              !request.prompt.isEmpty, request.prompt.utf8.count <= 65536 else {
            return Result(error: "invalidRequest")
        }
        let model = SystemLanguageModel.default
        guard case .available = model.availability,
            model.supportsLocale(Locale(identifier: "ko_KR")),
            model.supportsLocale(Locale(identifier: "en_US")) else {
            return Result(error: "modelUnavailable")
        }
        let session = LanguageModelSession(model: model)
        let start = DispatchTime.now().uptimeNanoseconds
        do {
            let response = try await session.respond(to: request.prompt,
                options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 512))
            let duration = (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            var result = Result(answer: response.content, elapsedMS: Int(duration))
            if #available(macOS 26.4, *) {
                result.promptTokens = try? await model.tokenCount(for: request.prompt)
                result.outputTokens = try? await model.tokenCount(for: response.content)
            }
            return result
        } catch {
            return Result(error: issue(error))
        }
    }

    static func main() async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        while let line = readLine() {
            let result = await answer(line)
            var bytes = try encoder.encode(result)
            bytes.append(10)
            FileHandle.standardOutput.write(bytes)
        }
    }
}
