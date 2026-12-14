import Foundation

extension LocalQwen {
    /// Invoke only after a separate download confirmation. The URL is pinned
    /// by the application, with no workspace or credential arguments.
    public static func download(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard status == .notInstalled else { throw LocalQwenError.unavailable }
        let delegate = QwenTransfer(progress)
        let session = URLSession(configuration: QwenTransfer.configuration())
        defer { session.invalidateAndCancel() }
        let file: URL
        let response: URLResponse
        do {
            (file, response) = try await session.download(for: URLRequest(url: remote), delegate: delegate)
        } catch {
            try Task.checkCancellation()
            throw LocalQwenError.transfer
        }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let reply = response as? HTTPURLResponse, reply.statusCode == 200,
              let url = reply.url, QwenTransfer.permitted(url) else { throw LocalQwenError.transfer }
        try Task.checkCancellation()
        try store.install(from: file) { progress(0.9 + 0.1 * $0) }
    }
}

final class QwenTransfer: NSObject, URLSessionDownloadDelegate, Sendable {
    private let progress: @Sendable (Double) -> Void
    init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    static func configuration() -> URLSessionConfiguration {
        let settings = URLSessionConfiguration.ephemeral
        settings.httpShouldSetCookies = false
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.urlCache = nil
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.timeoutIntervalForRequest = 45
        settings.timeoutIntervalForResource = 1800
        return settings
    }

    static func permitted(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased(), url.port == nil || url.port == 443,
              url.user == nil, url.password == nil, url.fragment == nil else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co")
            || host == "hf.co" || host.hasSuffix(".hf.co")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, Self.permitted(url), request.httpMethod == "GET" else {
            completionHandler(nil)
            return
        }
        completionHandler(URLRequest(url: url))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesWritten <= LocalQwen.size, totalBytesExpectedToWrite <= LocalQwen.size else {
            downloadTask.cancel()
            return
        }
        progress(0.9 * Double(totalBytesWritten) / Double(LocalQwen.size))
    }

    // The async download method returns the temporary file to its caller.
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {}
}
