import Foundation

/// Never expose request content, credentials, URLs or server error bodies in
/// user-facing error messages or diagnostics.
public enum MemoryEmbeddingError: LocalizedError, Equatable, Sendable {
    case disabled, missingAssets, appleInference
    case invalidBatch, invalidText(index: Int), unsupportedLanguage(index: Int)
    case invalidEndpoint, invalidModel, invalidRevision, invalidDimension
    case connectionChanged, credentialUnavailable
    case timeout, connectionFailed, http(Int), invalidResponse, responseTooLarge
    case wrongModel, invalidVector

    public var errorDescription: String? {
        switch self {
        case .disabled: return "Embeddings are turned off."
        case .missingAssets: return "This Mac lacks the selected Apple language model. Choose another model or use text search."
        case .appleInference: return "The Apple language model could not read this text. Try another model."
        case .invalidBatch: return "Send up to 32 texts per batch."
        case .invalidText(let index): return "Text \(index + 1) is blank or exceeds the byte limit for this operation."
        case .unsupportedLanguage(let index): return "Text \(index + 1) uses a different script. Try a multilingual model."
        case .invalidEndpoint: return "Enter an API base URL such as http://127.0.0.1:8765/v1. Use HTTPS off this Mac. Omit keys, query strings and fragments."
        case .invalidModel: return "Enter the exact model ID, up to 240 bytes without spaces."
        case .invalidRevision: return "Enter a model revision or build ID, up to 240 bytes without spaces."
        case .invalidDimension: return "Enter the server’s vector size from 1 to 4,096."
        case .connectionChanged: return "The selected Agents connection changed or is unavailable. Select a connection again."
        case .credentialUnavailable: return "The saved API key is unavailable. Check the connection in Agents."
        case .timeout: return "The embedding server timed out. Check that its model is ready."
        case .connectionFailed: return "Unable to reach the embedding server. Check the address and connection."
        case .http(300..<400): return "The server redirected the request. Enter its final API address directly."
        case .http(401), .http(403): return "The server denied access. Check the saved key and model permissions."
        case .http(429): return "The embedding server reached a limit. Try again later."
        case .http(let code): return "The embedding server returned HTTP \(code). Check its model, batch and context limits."
        case .invalidResponse: return "Expected one indexed floating-point vector per input."
        case .responseTooLarge: return "The embedding server returned too much data. Check the response format."
        case .wrongModel: return "The server returned a different model ID. Check its exact name."
        case .invalidVector: return "A vector was empty, nonfinite, zero or the wrong size. Check the model and dimensions."
        }
    }
}
