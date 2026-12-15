import Foundation
import Vision

/// Local OCR on the isolated preview windows. The test must see both the
/// Tasks filters and the new title, with the previous title gone. Keep the
/// recognized text out of diagnostics.
enum PeerScreenCheck {
    static func matches(_ file: URL, expected: String, excluded: [String]) throws -> Bool {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(url: file, options: [:]).perform([request])
        func words(_ text: String) -> String {
            text.lowercased().split(whereSeparator: { !$0.isLetter }).joined(separator: " ")
        }
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let text = " " + words(lines.joined(separator: " ")) + " "
        func visible(_ title: String) -> Bool { text.contains(" " + words(title) + " ") }
        return ["Tasks", "Open", "Inbox", "Done", expected].allSatisfy(visible) &&
            !excluded.contains(where: visible)
    }
}
