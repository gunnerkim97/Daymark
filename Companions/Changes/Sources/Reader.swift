import SwiftUI
import UniformTypeIdentifiers

enum Side: String, CaseIterable {
    case earlier = "Earlier"
    case later = "Later"
}

struct FileVersion: Sendable {
    let name: String
    let snapshot: Snapshot
    init(_ file: URL, sample: Bool = false) throws {
        let granted = file.startAccessingSecurityScopedResource()
        defer { if granted { file.stopAccessingSecurityScopedResource() } }
        snapshot = try Snapshot(file: file)
        name = sample ? "Example \(file.lastPathComponent)" : file.lastPathComponent
    }
}

struct Files: Sendable {
    var earlier: FileVersion?
    var later: FileVersion?
    var example = false
    var pair: Comparison? {
        guard let earlier, let later else { return nil }
        return Comparison(earlier: earlier.snapshot, later: later.snapshot)
    }
    func value(_ side: Side) -> FileVersion? { side == .earlier ? earlier : later }
    static func demo(in folder: URL) throws -> Files {
        try Files(earlier: FileVersion(folder.appendingPathComponent("Earlier.jsonl"), sample: true),
                  later: FileVersion(folder.appendingPathComponent("Later.jsonl"), sample: true), example: true)
    }
}

@MainActor final class Reader: ObservableObject {
    @Published private(set) var files = Files()
    @Published private(set) var comparison: Comparison?
    @Published private(set) var loading = false
    @Published private(set) var revealed = false
    @Published private(set) var filter = ChangeFilter.changes
    @Published private(set) var results = [Change]()
    @Published var query = "" { didSet { if query != oldValue { refilter(delay: true) } } }
    @Published var selected: Change.Key?
    @Published var error: String?
    @Published private(set) var trail = [Change.Key]()
    private var pending: Task<Void, Never>?
    private var pendingSearch: Task<Void, Never>?

    func choose(_ side: Side) {
        let panel = NSOpenPanel()
        panel.title = "Choose the \(side.rawValue.lowercased()) export"
        panel.prompt = "Choose"
        panel.allowedContentTypes = [UTType(filenameExtension: "jsonl") ?? .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        read(side, url: url)
    }

    func read(_ side: Side, url: URL) {
        let existing = files.example ? Files() : files
        let remaining = side == .earlier ? Files(later: existing.later) : Files(earlier: existing.earlier)
        load(recover: remaining) {
            var pair = remaining
            let version = try FileVersion(url)
            if side == .earlier { pair.earlier = version }
            else { pair.later = version }
            return pair
        }
    }

    func demo() {
        #if DEBUG && SWIFT_PACKAGE
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sample")
        #else
        guard let resources = Bundle.main.resourceURL else { return }
        let folder = resources.appendingPathComponent("Sample")
        #endif
        load { try Files.demo(in: folder) }
    }

    private func load(recover remaining: Files = Files(), _ work: @escaping @Sendable () throws -> Files) {
        clear()
        loading = true
        pending = Task {
            let worker = Task.detached(priority: .userInitiated) {
                let files = try work()
                return (files, files.pair)
            }
            do {
                let (pair, changes) = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                guard !Task.isCancelled else { return }
                show(pair, changes)
            } catch {
                guard !Task.isCancelled else { return }
                files = remaining
                self.error = (error as? ReadIssue)?.errorDescription ?? ReadIssue.file.errorDescription
                loading = false
            }
        }
    }

    func show(_ pair: Files, _ comparison: Comparison?) {
        files = pair
        self.comparison = comparison
        loading = false
        revealed = false
        filter = .changes
        trail.removeAll()
        selected = nil
        query = ""
        refilter()
    }

    func clear() {
        pending?.cancel()
        pending = nil
        show(Files(), nil)
        error = nil
    }

    func select(_ value: ChangeFilter) {
        filter = value
        trail.removeAll()
        query = ""
        refilter()
    }

    func follow(_ row: Change) {
        if let selected, selected != row.id {
            if trail.count >= 100 { trail.removeFirst() }
            trail.append(selected)
        }
        navigate(row)
    }

    private func navigate(_ row: Change) {
        filter = row.state
        query = ""
        refilter()
        selected = row.id
    }

    func back() {
        guard let key = trail.popLast(), let row = comparison?.find(key) else { return }
        navigate(row)
    }

    func toggleEarlier() {
        revealed.toggle()
        query = ""
        refilter()
    }

    private func refilter(delay: Bool = false) {
        pendingSearch?.cancel()
        guard let comparison else { results = []; return }
        guard delay else {
            replaceResults(comparison.matching(filter, query: query, reveal: revealed))
            return
        }
        let term = query, reveal = revealed, mode = filter
        pendingSearch = Task {
            do { try await Task.sleep(for: .milliseconds(135)) } catch { return }
            let found = await Task.detached {
                comparison.matching(mode, query: term, reveal: reveal)
            }.value
            if !Task.isCancelled { replaceResults(found) }
        }
    }

    private func replaceResults(_ rows: [Change]) {
        results = rows
        if !rows.contains(where: { $0.id == selected }) { selected = rows.first?.id }
    }
}
