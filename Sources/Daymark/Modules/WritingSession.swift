import SwiftUI
import AppKit
import DaymarkCore

extension ShapeStyle where Self == Color {
    static var writingInk: Color { .adaptive(0x8A4C29, 0xF0B58C) }
}

struct WritingMatch: Sendable {
    let document: UUID
    let section: UUID?
    let title: String
    let subtitle: String
    var key: String { "writing-" + document.uuidString + (section?.uuidString ?? "") }

    static func search(_ documents: [Manuscript], query: String) -> [Self] {
        guard !query.isEmpty else { return [] }
        var matches = [Self]()
        for book in documents {
            if book.draft.title.localizedStandardContains(query) {
                matches.append(Self(document: book.id, section: nil, title: book.draft.title, subtitle: "Manuscript"))
            }
            for section in book.draft.sections where matches.count < 6 {
                if section.title.localizedStandardContains(query) || section.body.localizedStandardContains(query) {
                    matches.append(Self(document: book.id, section: section.id, title: section.title, subtitle: book.draft.title))
                }
            }
            if matches.count >= 6 || Task.isCancelled { break }
        }
        return matches
    }
}

enum WritingForm: Identifiable {
    case new, details, section, rename, version, pin(ManuscriptSource?)

    var id: String { title }
    var title: String {
        switch self {
        case .new: "New manuscript"
        case .details: "Manuscript details"
        case .section: "New section"
        case .rename: "Rename section"
        case .version: "Save version"
        case .pin(let source): source == nil ? "Pin a passage" : "Replace passage"
        }
    }
}

struct WritingConfirmation: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let button: String
    let action: () -> Void
}

/// Keep the active buffer above the page lifetime. A failing save retains
/// every edit across navigation, including when a module gets hidden.
@MainActor
final class WritingSession: ObservableObject {
    enum Mode { case draft, read, versions, review, compile }
    enum Side { case outline, sources }
    struct Selection {
        let id = UUID()
        let section: UUID
        let range: NSRange
    }

    unowned let model: Workspace
    var service: WritingService { WritingService(database: model.db) }

    @Published private(set) var manuscript: Manuscript?
    @Published private(set) var pending: ManuscriptDraft?
    @Published private(set) var failure: String?
    @Published private(set) var recovered = false
    @Published private(set) var sectionID: UUID?
    @Published private(set) var mode: Mode = .draft
    @Published var side: Side?
    @Published var hideOutline = false
    @Published var hideSources = false
    @Published var selection: Selection?
    @Published var form: WritingForm?
    @Published var confirmation: WritingConfirmation?
    @Published var sourceFocus: UUID?
    @Published var versionFocus: UUID?
    @Published var formError: String?

    private var saveTask: Task<Void, Never>?
    weak var editor: WritingTextView?
    var draft: ManuscriptDraft? { pending ?? manuscript?.draft }
    var section: ManuscriptSection? { sectionID.flatMap { draft?.section($0) } }
    var index: Int? { draft?.sections.firstIndex { $0.id == sectionID } }
    var versions: [ManuscriptVersion] { model.items(ManuscriptVersion.self).filter { $0.snapshot.id == manuscript?.id } }
    var review: WritingReview? { manuscript.flatMap { model.item(WritingReview.self, id: $0.id) } }

    init(_ workspace: Workspace) { model = workspace }

    func route(_ location: Location) {
        guard location.page == .writing, flush() else { return }
        if case .writingSection(let id) = location.section, sectionID == id, manuscript?.id == location.id,
           mode == .draft, let current = manuscript, model.item(Manuscript.self, id: current.id) == current { return }
        if let requested = location.id {
            guard let book = model.item(Manuscript.self, id: requested) else {
                model.toast("That manuscript is no longer available.")
                return
            }
            load(book)
        } else if let previous = manuscript, let latest = model.item(Manuscript.self, id: previous.id) {
            load(latest, section: sectionID)
        } else {
            load(model.items(Manuscript.self).first)
        }
        switch location.section {
        case .writingSection(let id):
            if draft?.section(id) != nil { select(id) }
            else { model.toast("This section is no longer in the manuscript.") }
        case .writingNew: present(.new)
        case .writingReview:
            if model.enabled(.agents) { show(.review) }
        case .writingCheck: show(.compile)
        case .writingRead: show(.read)
        case .writingVersions: show(.versions)
        case .writingSources:
            if model.enabled(.library) { side = .sources; hideSources = false }
        default: break
        }
    }

    private func load(_ book: Manuscript?, section: UUID? = nil) {
        let changed = manuscript?.id != book?.id
        manuscript = book
        sectionID = section.flatMap { book?.draft.section($0)?.id } ?? book?.draft.nextSection?.id ?? book?.draft.sections.first?.id
        selection = nil
        side = nil
        sourceFocus = nil
        versionFocus = nil
        mode = .draft
        if changed {
            recovered = false
            counts.removeAll()
            lastCursor.removeAll()
        }
    }

    func open(_ book: Manuscript) {
        guard flush(), let latest = model.item(Manuscript.self, id: book.id) else { return }
        load(latest)
        model.location = Location(page: .writing, id: book.id)
    }

    func select(_ id: UUID, range: NSRange? = nil) {
        guard flush(), draft?.section(id) != nil else { return }
        selection = range.map { Selection(section: id, range: $0) }
        sectionID = id
        mode = .draft
        side = nil
        if model.page == .writing, let manuscript {
            let target = Location(page: .writing, id: manuscript.id, section: .writingSection(id))
            if target != model.location { model.location = target }
        }
    }

    func step(_ offset: Int) {
        guard let index, let draft, draft.sections.indices.contains(index + offset) else { return }
        select(draft.sections[index + offset].id)
    }

    func move(_ offset: Int) {
        guard let index, let sectionID else { return }
        change { try $0.move(sectionID, to: index + offset) }
    }

    func show(_ target: Mode) {
        guard flush(), manuscript != nil else { return }
        if target == .review && !model.enabled(.agents) { return }
        mode = target
        side = nil
    }

    func showSource(_ source: UUID) {
        guard model.enabled(.library), flush() else { return }
        mode = .draft
        hideSources = false
        side = .sources
        sourceFocus = source
    }

    func reveal(_ marker: WritingMarker?) {
        guard model.enabled(.library) else { return }
        guard let marker, let source = draft?.sources.first(where: { $0.key == marker.key }) else {
            model.toast("Place the cursor in a citation marker to inspect the source.")
            return
        }
        showSource(source.id)
    }

    func firstUse(of source: ManuscriptSource) {
        guard let draft else { return }
        for section in draft.sections where section.body.contains(source.key) {
            if let marker = WritingMarker.scan(section.body).first(where: { $0.key == source.key }) {
                select(section.id, range: marker.range)
                return
            }
        }
        model.toast("This passage has no complete markers.")
    }

    func present(_ next: WritingForm) {
        guard flush() else { return }
        formError = nil
        form = next
    }

    func edit(_ text: String, section id: UUID) {
        guard id == sectionID, var working = draft else { return }
        do {
            try working.change(id) {
                $0.body = text
                $0.finished = false
            }
            pending = working
            saveTask?.cancel()
            saveTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                self?.flush(commitMarkedText: false)
            }
        } catch { failure = error.localizedDescription }
    }

    @discardableResult
    func flush(commitMarkedText: Bool = true) -> Bool {
        if let editor, editor.section == sectionID, editor.hasMarkedText() {
            guard commitMarkedText else { return false }
            editor.unmarkText()
            if !editor.string.utf8.elementsEqual((section?.body ?? "").utf8) {
                edit(editor.string, section: editor.section)
            }
        }
        saveTask?.cancel()
        guard let pending, let manuscript else { return true }
        do {
            let saved = try service.autosave(pending, replacing: manuscript)
            recovered = recovered || saved.id != manuscript.id
            self.manuscript = saved
            self.pending = nil
            failure = nil
            model.reload()
            if saved.id != manuscript.id {
                model.toast("Another edit arrived. Your writing is safe in a recovered copy.")
                if model.page == .writing { model.location = Location(page: .writing, id: saved.id) }
            }
            return true
        } catch {
            failure = error.localizedDescription
            return false
        }
    }

    func canQuit() -> Bool {
        guard !flush() else { return true }
        let alert = NSAlert()
        alert.messageText = "A manuscript has unsaved changes"
        alert.informativeText = "Return to Writing room to keep editing or retry the save. Quitting now discards these changes."
        alert.addButton(withTitle: "Keep Daymark open")
        alert.addButton(withTitle: "Discard and quit")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @discardableResult
    func perform(_ work: () throws -> Void) -> Bool {
        do {
            try work()
            model.reload()
            formError = nil
            return true
        } catch {
            if form != nil { formError = error.localizedDescription }
            else { model.report(error) }
            model.reload()
            return false
        }
    }

    @discardableResult
    func change(before label: String? = nil, _ edit: (inout ManuscriptDraft) throws -> Void) -> Bool {
        guard flush(), let manuscript else { return false }
        return perform {
            var next = manuscript.draft
            try edit(&next)
            self.manuscript = try service.save(next, replacing: manuscript, savingBefore: label)
        }
    }

    func create(title: String, target: Int?, first: String) -> Bool {
        guard flush() else { return false }
        let success = perform {
            let draft = ManuscriptDraft(title: title, target: target, sections: [ManuscriptSection(title: first)])
            load(try service.save(draft))
        }
        if success { model.location = Location(page: .writing, id: manuscript?.id) }
        return success
    }

    func addSection(title: String) -> Bool {
        let fresh = ManuscriptSection(title: title)
        guard change({ $0.sections.append(fresh) }) else { return false }
        select(fresh.id)
        return true
    }

    func saveVersion(_ label: String) -> Bool {
        guard flush(), let manuscript else { return false }
        let success = perform { versionFocus = try service.checkpoint(manuscript, label: label).id }
        if success { model.toast("Version saved") }
        return success
    }

    func pin(_ passage: RehearsalPassage, replacing source: ManuscriptSource?) -> Bool {
        let pinned = ManuscriptSource(id: source?.id ?? UUID(), passage: passage)
        let success = change(before: source == nil ? nil : "Before replacing passage") { draft in
            if let source {
                guard let position = draft.sources.firstIndex(of: source) else { throw DaymarkError("Reopen the shelf.") }
                draft.sources[position] = pinned
            } else {
                if let existing = draft.sources.first(where: { $0.passage == passage }) {
                    throw DaymarkError("This passage is already pinned as \(existing.key).")
                }
                draft.sources.insert(pinned, at: 0)
            }
        }
        if success { showSource(pinned.id) }
        return success
    }

    func insert(_ source: ManuscriptSource, quotation: Bool) {
        guard let id = sectionID, let section, draft?.sources.contains(source) == true else { return }
        let marker = quotation ? source.quotation : source.citation
        if let editor, editor.window != nil, editor.section == id {
            editor.insertMarker(marker)
        } else {
            // When the shelf replaces the editor on compact displays, use
            // the last selection's end. Never overwrite a selection.
            let text = section.body as NSString
            let cursor = min(lastCursor[id] ?? text.length, text.length)
            let point = Range(NSRange(location: cursor, length: 0), in: section.body) == nil ? text.length : cursor
            let replacement = text.replacingCharacters(in: NSRange(location: point, length: 0), with: marker)
            edit(replacement, section: id)
            let end = point + marker.utf16.count
            lastCursor[id] = end
            selection = Selection(section: id, range: NSRange(location: end, length: 0))
        }
        side = nil
    }

    private var sourceChecks: (UUID?, [ManuscriptSource], [UUID: WritingProof.State])?
    private var latestProof: (UUID, UUID?, WritingProof)?

    func sourceStates(_ sources: [ManuscriptSource]) -> [UUID: WritingProof.State] {
        let enabled = model.enabled(.library)
        let stamp = enabled ? model.stamp(Note.self) : nil
        if let cached = sourceChecks, cached.0 == stamp, cached.1 == sources { return cached.2 }
        let states = WritingProof.inspect(sources, notes: enabled ? model.items(Note.self) : nil)
        sourceChecks = (stamp, sources, states)
        return states
    }

    func proof(of book: Manuscript) -> WritingProof {
        let enabled = model.enabled(.library)
        let noteStamp = enabled ? model.stamp(Note.self) : nil
        if let cached = latestProof, cached.0 == book.revision, cached.1 == noteStamp,
           cached.2.manuscript == book { return cached.2 }
        let fresh = WritingProof(book, notes: enabled ? model.items(Note.self) : nil)
        latestProof = (book.revision, noteStamp, fresh)
        return fresh
    }

    var lastCursor: [UUID: Int] = [:]
    private var counts: [UUID: (String, Int)] = [:]

    func words(in section: ManuscriptSection) -> Int {
        // Keep the expensive system word tokenizer out of typing events.
        if pending != nil, let cached = counts[section.id] { return cached.1 }
        if let entry = counts[section.id], entry.0.utf8.elementsEqual(section.body.utf8) { return entry.1 }
        let value = section.words
        counts[section.id] = (section.body, value)
        return value
    }

    func wordLabel(_ draft: ManuscriptDraft) -> String {
        let count = words(in: draft)
        return count == 1 ? "1 word" : "\(count.formatted()) words"
    }

    func wordLabel(_ section: ManuscriptSection) -> String {
        let count = words(in: section)
        return count == 1 ? "1 word" : "\(count.formatted()) words"
    }

    func words(in draft: ManuscriptDraft) -> Int {
        draft.sections.reduce(0) { $0 + words(in: $1) }
    }

    func remove(_ section: ManuscriptSection) {
        guard flush(), let book = manuscript, book.draft.sections.count > 1 else { return }
        confirmation = WritingConfirmation(title: "Remove “\(section.title)”?",
            message: "You can recover it from a saved version of the manuscript.", button: "Remove section") { [weak self] in
            guard let self, self.manuscript == book, self.change(before: "Before removing section", {
                $0.sections.removeAll { $0.id == section.id }
            }) else { return }
            if let first = self.draft?.sections.first { self.select(first.id) }
        }
    }

    func removeBook() {
        guard flush(), let book = manuscript else { return }
        let ids = Set(versions.map(\.id)), request = review
        confirmation = WritingConfirmation(title: "Delete “\(book.draft.title)”?",
            message: "Permanently delete this manuscript, its \(ids.count) saved versions and any review. Library notes stay intact.",
            button: "Delete manuscript") { [weak self] in
            guard let self, self.perform({ try self.service.delete(book, versions: ids, review: request) }) else { return }
            self.load(self.model.items(Manuscript.self).first)
            self.model.location = Location(page: .writing, id: self.manuscript?.id)
        }
    }

    func restore(_ version: ManuscriptVersion) {
        guard flush(), let book = manuscript else { return }
        confirmation = WritingConfirmation(title: "Restore “\(version.label)”?",
            message: "Your current manuscript will be saved as a separate version first.", button: "Restore version") { [weak self] in
            guard let self else { return }
            self.perform { self.load(try self.service.restore(version, replacing: book)) }
        }
    }

    func apply(_ review: WritingReview) {
        guard flush(), let book = manuscript else { return }
        if perform({ load(try service.apply(review, replacing: book), section: review.sectionID) }) {
            model.toast("Rewrite applied. Your previous version is saved.")
        }
    }
}
