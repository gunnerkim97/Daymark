import DaymarkCore
import SwiftUI

extension ShapeStyle where Self == Color {
    static var watchInk: Color { Color.adaptive(0x087367, 0x63CFC1) }
}

extension Workspace {
    var watchPolicy: WatchPolicy? {
        guard enabled(.watchlist), let policy = try? MemoryPolicy.current(db) else { return nil }
        return WatchPolicy(disabled: Set(prefs.disabled.map(\.rawValue)), exclusions: policy.exclusions)
    }

    func watchJob<T: Sendable>(_ operation: @escaping @Sendable (WatchService) throws -> T) async throws -> T {
        let url = db.url
        let job = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try operation(WatchService(database: Database(url: url)))
        }
        return try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
    }

    func openWatch(_ entry: WatchEntry, version: WatchVersion? = nil, change: Int? = nil) {
        guard let chosen = version ?? entry.nextVersion else { return }
        go(.watchlist, id: entry.id, section: .watchChange(chosen.id, change ?? chosen.nextIndex ?? 0))
    }

    func followWatch(_ link: WatchReference) {
        switch link.destination {
        case .task: go(.tasks, id: link.target)
        case .note: go(.library, id: link.target)
        case .decision: openDecisions(link.target)
        case .question:
            go(.research, id: link.target, section: link.referenceID.map(PageSection.researchHighlight) ?? .main)
        case .manuscript: go(.writing, id: link.target, section: .writingSources)
        case .card: go(.rehearsal, id: link.target)
        }
    }
}

struct WatchRow: Identifiable, Sendable {
    let entry: WatchEntry
    let title: String
    var id: UUID { entry.id }
    var file: Bool { entry.noteID == nil }
    var symbol: String { file ? "doc.text" : "books.vertical" }
    var origin: String { file ? "Text file" : "Library" }
    var tint: Color { file ? .tide : .iris }
    var date: Date { entry.versions.last?.date ?? .distantPast }
}

struct WatchFollowUp: Identifiable, Sendable {
    let source: WatchRow
    let task: WorkItem
    let version: WatchVersion
    let number: Int
    let change: Int
    var id: UUID { task.id }
}

/// A shared, lightweight projection for the page and both widgets. Hidden
/// sources contribute neither their names nor their tasks to dashboard counts.
struct WatchShelf: Sendable {
    var sources: [WatchRow] = []
    var unavailable: [WatchEntry] = []
    var tasks: [WatchFollowUp] = []
    var pending: [WatchRow] { sources.filter { $0.entry.pending > 0 } }
    var count: Int { sources.reduce(0) { $0 + $1.entry.pending } }
    var openTasks: [WatchFollowUp] { tasks.filter { !$0.task.isDone } }

    @MainActor init(_ model: Workspace) {
        guard model.enabled(.watchlist) else { return }
        let entries = model.items(WatchEntry.self)
        guard !entries.isEmpty, let policy = model.watchPolicy else { return }
        let relevant = Set(entries.compactMap(\.noteID))
        let notes = relevant.isEmpty || !model.enabled(.library) ? [] : model.items(Note.self).filter { relevant.contains($0.id) }
        let byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let work = model.enabled(.tasks) ? model.tasks : []
        let items = Dictionary(work.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<UUID>()
        for entry in entries {
            let name: String
            if let noteID = entry.noteID {
                guard let note = byID[noteID], policy.note(note, assigned: note.taskID.flatMap { items[$0] }) else {
                    unavailable.append(entry)
                    continue
                }
                name = note.title.isEmpty ? "Untitled note" : note.title
            } else { name = entry.fileName ?? "Text file" }
            let row = WatchRow(entry: entry, title: name)
            sources.append(row)
            for (number, version) in entry.versions.enumerated() {
                for (index, decision) in version.decisions {
                    guard let id = decision.taskID, let value = items[id],
                          policy.task(value), seen.insert(id).inserted else { continue }
                    tasks.append(WatchFollowUp(source: row, task: value, version: version,
                                               number: number + 1, change: index))
                }
            }
        }
        sources.sort { a, b in
            let x = a.entry.pending > 0, y = b.entry.pending > 0
            if x != y { return x }
            if x && a.entry.nextDate != b.entry.nextDate { return a.entry.nextDate < b.entry.nextDate }
            if a.date != b.date { return a.date > b.date }
            return a.id.uuidString < b.id.uuidString
        }
        tasks.sort {
            if $0.task.isDone != $1.task.isDone { return $1.task.isDone }
            if $0.task.createdAt != $1.task.createdAt { return $0.task.createdAt > $1.task.createdAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

/// Avoid rescanning an entire shelf on a keystroke or hover. The workspace
/// revision includes writes from other clients, removals and time zone changes.
@MainActor
final class WatchShelfCache {
    private var cached: (Int, Set<ModuleID>, WatchShelf)?

    func read(_ model: Workspace) -> WatchShelf {
        if let (revision, disabled, value) = cached,
           revision == model.revision && disabled == model.prefs.disabled { return value }
        let value = WatchShelf(model)
        cached = (model.revision, model.prefs.disabled, value)
        return value
    }
}

struct WatchPrimary: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.paper).padding(.horizontal, 13).frame(height: 32)
            .background(.watchInk.opacity(configuration.isPressed ? 0.78 : 1), in: RoundedRectangle(cornerRadius: 9))
            .opacity(enabled ? 1 : 0.55).contentShape(Rectangle())
    }
}

extension WatchReference.Destination {
    var name: String {
        switch self {
        case .task: return "Task"
        case .decision: return "Decision"
        case .note: return "Note"
        case .question: return "Research"
        case .manuscript: return "Writing"
        case .card: return "Rehearsal"
        }
    }
    var icon: String {
        switch self {
        case .task: return "checklist"
        case .decision: return "checkmark.seal"
        case .note: return "doc.text"
        case .question: return "text.magnifyingglass"
        case .manuscript: return "text.book.closed"
        case .card: return "rectangle.on.rectangle.angled"
        }
    }
}

extension WatchChange.Kind {
    var tint: Color {
        switch self {
        case .added: return .good
        case .removed: return .coral
        case .edited: return .watchInk
        case .moved: return .iris
        default: return .tide
        }
    }
    var symbol: String {
        switch self {
        case .added: return "plus"
        case .removed: return "minus"
        case .edited: return "pencil"
        case .moved: return "arrow.up.arrow.down"
        case .title: return "textformat"
        case .address: return "link"
        case .endings: return "return"
        }
    }
}
