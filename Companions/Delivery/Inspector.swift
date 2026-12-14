import AppKit
import SwiftUI
import CryptoKit
import UniformTypeIdentifiers

extension DeliveryKind {
    var label: String {
        switch self {
        case .identical: return "Unchanged"
        case .relocated: return "Moved"
        case .changed: return "Changed"
        case .missing: return "Missing"
        case .added: return "Added"
        }
    }
    var symbol: String {
        switch self {
        case .identical: return "checkmark.circle"
        case .relocated: return "arrow.turn.up.right"
        case .changed: return "pencil.line"
        case .missing: return "minus.circle"
        case .added: return "plus.circle"
        }
    }
    var color: Color {
        switch self {
        case .identical: return Color(nsColor: .systemTeal)
        case .relocated: return .indigo
        case .changed: return Color(nsColor: .systemOrange)
        case .missing: return .red
        case .added: return .blue
        }
    }
}

@MainActor final class Inspector: ObservableObject {
    struct Source {
        let label: String
        let value: DeliveryManifest
    }

    @Published private(set) var original: Source?
    @Published private(set) var destination: Source?
    @Published private(set) var demoMode = false
    @Published private(set) var rows: [DeliveryChange] = []
    @Published private(set) var totals: [DeliveryKind: Int] = [:]
    @Published private(set) var progress: String?
    @Published private(set) var error: String?
    @Published private(set) var saved: String?
    @Published var filter: DeliveryKind? { didSet { refreshResults() } }
    @Published var query = "" { didSet { refreshResults() } }
    @Published private(set) var visible: [DeliveryChange] = []
    private var searchTask: Task<Void, Never>?
    @Published var selection: String?
    @Published private(set) var checkedAt: Date?
    private var folder: URL?
    private var job: Task<Void, Never>?
    private var generation = UUID()

    var comparing: Bool { original != nil && destination != nil }
    var canSave: Bool { folder != nil && destination != nil && !demoMode && progress == nil }
    var differences: Int { rows.count - totals[.identical, default: 0] }
    var selected: DeliveryChange? { rows.first { $0.id == selection } }
    private func refreshResults() {
        selection = nil
        searchTask?.cancel()
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = rows
        let kind = filter
        if term.isEmpty {
            visible = kind.map { match in source.filter { $0.kind == match } } ?? source
            return
        }
        if source.count <= 1_000 {
            visible = Self.matching(source, kind: kind, term: term)
        } else {
            visible = []
            searchTask = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                let work = Task.detached { Self.matching(source, kind: kind, term: term) }
                let result = await withTaskCancellationHandler(operation: { await work.value },
                                                               onCancel: { work.cancel() })
                guard !Task.isCancelled else { return }
                self?.visible = result
            }
        }
    }

    private nonisolated static func matching(_ source: [DeliveryChange], kind: DeliveryKind?, term: String) -> [DeliveryChange] {
        var matches: [DeliveryChange] = []
        for row in source {
            if Task.isCancelled { return [] }
            if let kind, row.kind != kind { continue }
            if row.path.localizedStandardContains(term) ||
                (row.kind == .relocated && row.before?.path.localizedStandardContains(term) == true) {
                matches.append(row)
            }
        }
        return matches
    }

    private nonisolated static func single(_ source: DeliveryManifest, original: Bool) -> [DeliveryChange] {
        source.files.map {
            DeliveryChange(kind: .identical, before: original ? $0 : nil, after: original ? nil : $0)
        }
    }

    func clear() {
        cancel()
        original = nil
        destination = nil
        folder = nil
        checkedAt = nil
        demoMode = false
        saved = nil
        error = nil
        resetTable()
    }

    func recheck() {
        guard let folder, canSave else { return }
        open(folder, manifest: false)
    }

    private func restoreSingleInput() {
        guard !comparing, let source = original ?? destination else { return }
        apply(Self.single(source.value, original: original != nil))
    }

    func cancel() {
        if progress != nil { restoreSingleInput() }
        generation = UUID()
        job?.cancel()
        job = nil
        progress = nil
    }

    private func resetTable() {
        rows = []
        query = ""
        filter = nil
        totals = [:]
    }

    private func apply(_ changes: [DeliveryChange]) {
        rows = changes
        refreshResults()
        totals = Dictionary(grouping: changes, by: \.kind).mapValues(\.count)
        selection = changes.first(where: { $0.kind != .identical })?.id ?? changes.first?.id
    }

    func example() {
        clear()
        do {
            func item(_ path: String, _ contents: String) -> DeliveryFile {
                let data = Data(contents.utf8)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                return DeliveryFile(path: path, size: Int64(data.count), sha256: digest)
            }
            let shared = [item("Print/Colophon.txt", "Printed in Seoul on uncoated stock.\n"),
                          item("Texts/서문.md", "기록과 인쇄의 시간"), item("Credits.txt", "Cover by Mina Park\n")]
            let a = try DeliveryManifest(files: shared + [
                item("Print/표지.txt", "25,000원"), item("Texts/Essay.md", "Second printing"),
                item("Print/Binding.txt", "Fold 12 mm")])
            let b = try DeliveryManifest(files: shared + [
                item("Print/표지.txt", "2,500원"), item("Texts/Final/Essay.md", "Second printing"),
                item("Print/Paper.txt", "Warm white 100 gsm")])
            original = Source(label: "Print approval.json", value: a)
            destination = Source(label: "Catalogue for press", value: b)
            demoMode = true
            apply(a.compare(to: b))
            selection = rows.first(where: { $0.kind == .changed })?.id
        } catch { self.error = error.localizedDescription }
    }

    func choose(manifest: Bool) {
        guard progress == nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = !manifest
        panel.canChooseFiles = manifest
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        if manifest { panel.allowedContentTypes = [.json] }
        panel.prompt = manifest ? "Open manifest" : "Check folder"
        panel.message = manifest ? "Choose the original list of file names and checksums." :
            "Daymark reads visible files inside this folder and its subfolders. It skips hidden items and symbolic links."
        if panel.runModal() == .OK, let url = panel.url { open(url, manifest: manifest) }
    }

    func open(_ url: URL, manifest: Bool) {
        if demoMode { clear() }
        cancel()
        let token = generation
        error = nil
        saved = nil
        resetTable()
        if manifest { original = nil }
        else { destination = nil; folder = nil; checkedAt = nil }
        progress = manifest ? "Checking manifest…" : "Reading folder…"
        let other = manifest ? destination?.value : original?.value
        let update: @Sendable (Int, Int64) -> Void = { [weak self] count, bytes in
            Task { @MainActor [weak self] in
                guard let self, token == self.generation, self.progress != nil else { return }
                self.progress = "Read \(count.formatted()) files   \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
            }
        }
        let work = Task.detached(priority: .userInitiated) { () throws -> (DeliveryManifest, [DeliveryChange]) in
            let active = url.startAccessingSecurityScopedResource()
            defer { if active { url.stopAccessingSecurityScopedResource() } }
            let value = try manifest ? DeliveryManifest.load(url) : DeliveryManifest.scan(url, progress: update)
            try Task.checkCancellation()
            let baseline = manifest ? value : other
            let current = manifest ? other : value
            // A single source can still be inspected. The view withholds
            // comparison labels until a second source is available.
            let changes: [DeliveryChange]
            if let baseline, let current { changes = baseline.compare(to: current) }
            else { changes = Self.single(value, original: manifest) }
            return (value, changes)
        }
        job = Task { [weak self] in
            do {
                let (value, changes) = try await withTaskCancellationHandler(operation: {
                    try await work.value
                }, onCancel: { work.cancel() })
                guard let self, token == self.generation else { return }
                let source = Source(label: url.lastPathComponent, value: value)
                if manifest { self.original = source }
                else { self.destination = source; self.folder = url; self.checkedAt = Date() }
                self.apply(changes)
                self.progress = nil
                self.job = nil
            } catch {
                guard let self, token == self.generation else { return }
                self.progress = nil
                self.job = nil
                self.restoreSingleInput()
                self.error = error.localizedDescription
            }
        }
    }

    func saveAs() {
        guard canSave, let folder else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = folder.lastPathComponent + " manifest.json"
        panel.allowedContentTypes = [.json]
        panel.message = "This saves the last scan. If you edited the folder, cancel and check again. Choose a new file outside the folder. Relative names, byte counts and SHA-256 checksums can identify private work."
        if panel.runModal() == .OK, let url = panel.url { save(to: url) }
    }

    func save(to url: URL) {
        guard canSave, let folder, let value = destination?.value else { return }
        let active = url.startAccessingSecurityScopedResource()
        defer { if active { url.stopAccessingSecurityScopedResource() } }
        error = nil
        saved = nil
        do {
            try DeliveryManifest.requireOutside(url, folder: folder)
            try value.encoded().write(to: url, options: .withoutOverwriting)
            saved = url.lastPathComponent
        } catch { self.error = error.localizedDescription }
    }
}
