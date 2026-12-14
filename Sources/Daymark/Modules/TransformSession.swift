import DaymarkCore
import SwiftUI

struct TransformInput: Sendable {
    let source: TableSource
    let title: String
    var tableID: UUID?
    var sample = false

    static func sampleRows() throws -> Self {
        let text = """
        Ticket,Name,Pickup,Studio
        007,Hana,007,Bookbinding
        014,민서,028,Printmaking
        000,🧑🏽‍🎨,901,Letterpress
        103,Carina,090,Drawing
        104,Ren,066,Printmaking
        105,June,008,Bookbinding
        106,Sam,045,Drawing
        107,Alex,306,Letterpress
        """
        return Self(source: try TableSource(data: Data(text.utf8)), title: "Workshop tickets", sample: true)
    }
}

struct TransformRequest: Identifiable {
    let id = UUID()
    var rule: TransformRule?
    var selection: String?
    var table: TableWorkbook?
    var revision: TableRevision?
}

/// The working set lives only for this launch. Keep input, edits and outputs
/// off persistent records, navigation history, widget projections and tools.
@MainActor
final class TransformSession: ObservableObject {
    @Published var request: TransformRequest?
    @Published private(set) var input: TransformInput?
    @Published private(set) var record = 2
    @Published var example = ""
    @Published private(set) var choices = [TransformInference]()
    @Published private(set) var correction = [Int: String]()
    @Published private(set) var pattern: TransformPattern?
    @Published private(set) var report: TransformResult?
    @Published private(set) var working = false
    @Published var error: String?

    private var nonce = UUID()
    private var operation: Task<Void, Never>?
    var question: TransformInference? { pattern == nil ? choices.last : nil }

    func clear() {
        cancel()
        input = nil
        request = nil
        record = 2
        example = ""
        choices = []
        correction = [:]
        pattern = nil
        report = nil
        error = nil
    }

    func hideTables() {
        if input?.tableID != nil { clear() }
        if request?.table != nil { request = nil }
    }

    func load(_ data: TransformInput, applying rule: TransformPattern? = nil) {
        clear()
        input = data
        if let rule { use(rule) }
        else if data.sample {
            example = "Hana / 007"
            learn()
        }
    }

    func sample() {
        do { load(try TransformInput.sampleRows()) }
        catch { self.error = error.localizedDescription }
    }

    func resetExample(record: Int? = nil) {
        cancel()
        if let record, let input, record >= 2, record - 2 < input.source.rows.count {
            self.record = record
            example = ""
        }
        choices = []
        pattern = nil
        report = nil
        error = nil
    }

    func back() {
        cancel()
        error = nil
        if pattern != nil {
            pattern = nil
            report = nil
        } else if !choices.isEmpty { choices.removeLast() }
    }

    func learn() {
        guard let source = input?.source else { return }
        let sample = example
        let seed = record
        search { try TransformInference(source: source, record: seed, example: sample) }
    }

    func answer(_ choice: TransformInference.Choice) {
        guard let source = input?.source else { return }
        search { try TransformInference(source: source, patterns: choice.patterns) }
    }

    private func search(_ lookup: @escaping @Sendable () throws -> TransformInference) {
        guard let source = input?.source else { return }
        let changes = correction
        perform({
            let inference = try lookup()
            let result = try inference.resolved.map { try TransformResult(source: source, pattern: $0, corrections: changes) }
            return (inference, result)
        }, then: { current, value in
            if let match = value.0.resolved {
                current.pattern = match
                current.report = value.1
            } else { current.choices.append(value.0) }
        })
    }

    func use(_ rule: TransformPattern) {
        apply(rule, edits: correction)
    }

    func correct(_ record: Int, value: String?) {
        guard let pattern else { return }
        var edits = correction
        edits[record] = value
        apply(pattern, edits: edits)
    }

    private func apply(_ rule: TransformPattern, edits: [Int: String]) {
        guard let source = input?.source else { return }
        perform({ try TransformResult(source: source, pattern: rule, corrections: edits) }, then: { current, result in
            current.pattern = rule
            current.report = result
            current.correction = edits
        })
    }

    func cancel() {
        nonce = UUID()
        operation?.cancel()
        operation = nil
        working = false
    }

    private func perform<Output: Sendable>(_ work: @escaping @Sendable () throws -> Output,
                                          then finish: @escaping (TransformSession, Output) -> Void) {
        cancel()
        error = nil
        working = true
        let id = nonce
        operation = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated, operation: work)
            do {
                let value = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                guard let self, self.nonce == id, !Task.isCancelled else { return }
                self.working = false
                finish(self, value)
            } catch {
                guard let self, self.nonce == id, !Task.isCancelled else { return }
                self.working = false
                self.error = error.localizedDescription
            }
        }
    }
}

extension Workspace {
    func transformSelection(_ text: String) throws {
        guard enabled(.transforms) else { throw DaymarkError("Enable Transforms in Daymark Settings first.") }
        guard !text.isEmpty, text.utf8.count <= TableSource.byteLimit, !text.contains("\0") else {
            throw DaymarkError("Select up to 3 MB of table text including a header.")
        }
        guard transformSession.request == nil else { throw DaymarkError("Finish the current input first.") }
        go(.transforms)
        transformSession.request = TransformRequest(selection: text)
    }

    func changeTransform(_ before: TransformRule?, to next: TransformRule?, message: String) throws {
        guard enabled(.transforms) else { throw DaymarkError("Transforms is off.") }
        try TransformService(database: db).replace(before, with: next)
        reload()
        toast(message) { [weak self] in
            guard let self, self.enabled(.transforms) else { return }
            do {
                try TransformService(database: self.db).replace(next, with: before)
                self.reload()
            } catch { self.reload(); self.report(error) }
        }
    }
}
