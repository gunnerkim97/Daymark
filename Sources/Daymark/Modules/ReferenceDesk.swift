import SwiftUI
import DaymarkCore

struct ReferenceDesk: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    private let openNote: (UUID) -> Void
    @State private var source: UUID?
    @State private var audit: ReferenceAudit?
    @State private var focus: ReferenceAudit.Entry.ID?
    @State private var review: ReferenceChange?
    @State private var receipt: ReferenceService.Receipt?
    @State private var issue: String?
    @State private var saving = false
    @State private var selected = ReviewSection.pending
    @State private var query = ""

    init(source: UUID? = nil, initial: ReferenceAudit? = nil, focus: ReferenceAudit.Entry.ID? = nil,
         review: ReferenceChange? = nil, open: @escaping (UUID) -> Void) {
        openNote = open
        _source = State(initialValue: source)
        _audit = State(initialValue: initial)
        _focus = State(initialValue: focus)
        _review = State(initialValue: review)
    }

    enum ReviewSection: String, CaseIterable {
        case pending = "Needs review", chosen = "Chosen", automatic = "By title"
        func includes(_ state: ReferenceAudit.State) -> Bool {
            switch self {
            case .pending: state.needsReview
            case .chosen: state == .chosen
            case .automatic: state == .automatic
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                if focus != nil {
                    Button(action: back) {
                        Image(systemName: "chevron.left").frame(width: 14)
                    }.accessibilityLabel("Go back").help("Go back (Esc)").keyboardShortcut(.cancelAction)
                } else {
                    Image(systemName: "link").font(.system(size: 16, weight: .semibold)).foregroundStyle(.tide)
                }
                Text(review != nil ? "Review change" : focus == nil ? "Link review" : "Choose a note")
                    .font(.system(size: 19, weight: .semibold)).tracking(-0.3)
                Spacer(minLength: 4)
                if source != nil && focus == nil {
                    Button("Show all notes") { source = nil; query = ""; selected = .pending }
                }
                if focus == nil { Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
                else { Button("Close") { dismiss() } }
            }
            if !model.enabled(.library) {
                EmptyPanel("Library is off", symbol: "books.vertical",
                           message: "Enable Library to review or update written links.")
            } else if let review {
                ReferencePreview(review: review, back: back, save: save).disabled(issue != nil)
            } else if let audit {
                if let focus {
                    if let entry = audit.entries.first(where: { $0.id == focus }), let source = audit.note(focus.noteID) {
                        ReferencePicker(audit: audit, entry: entry, source: source, open: open, choose: { preview(entry, $0, in: audit) })
                            .id(entry.id)
                    } else {
                        EmptyPanel("Link no longer available", symbol: "link", message: "Go back to review the current titles.")
                    }
                } else {
                    ReferenceQueue(audit: audit, source: source, section: $selected, query: $query, open: open) { entry in
                        focus = entry.id
                        issue = nil
                    }
                }
            } else {
                ProgressView("Checking written links…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let issue {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.amber)
                    Text(issue).font(.callout).lineLimit(3).help(issue)
                    Spacer(minLength: 0)
                    Button("Refresh") { refresh() }
                }
            } else if let receipt, focus == nil {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.good)
                    Text("Link updated").fontWeight(.medium)
                    Spacer()
                    Button("Open source") { open(receipt.saved.id) }
                    Button("Undo") { undo(receipt) }
                }
            }
        }.disabled(saving)
            .overlay { if saving { ProgressView().controlSize(.small).padding(12).panel(padding: 0) } }
            .padding(20).frame(width: 566, height: 484, alignment: .topLeading)
            .background(.canvas).foregroundStyle(.ink)
            .interactiveDismissDisabled(saving)
            .task(id: model.stamp(Note.self)) { await reload() }
    }

    private func reload() async {
        let stamp = model.stamp(Note.self)
        let records = model.items(Note.self)
        let result = await Task.detached(priority: .userInitiated) { ReferenceAudit(notes: records) }.value
        guard !Task.isCancelled, model.stamp(Note.self) == stamp else { return }
        let firstLoad = audit == nil
        audit = result
        if let source, firstLoad {
            let scoped = result.entries.filter { $0.id.noteID == source }
            selected = ReviewSection.allCases.first { group in scoped.contains { group.includes($0.state) } } ?? .pending
        }
    }

    private func open(_ id: UUID) {
        guard model.enabled(.library), !saving, model.item(Note.self, id: id) != nil else { return }
        dismiss()
        openNote(id)
    }

    private func back() {
        guard !saving else { return }
        issue = nil
        if review != nil { review = nil } else { focus = nil }
    }

    private func preview(_ entry: ReferenceAudit.Entry, _ candidate: UUID?, in audit: ReferenceAudit) {
        guard model.enabled(.library), !saving else { return }
        do {
            review = try audit.preview(source: entry.id.noteID, title: entry.text, target: candidate)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    private func refresh() {
        issue = nil
        review = nil
        focus = nil
        model.reload()
    }

    private func save() {
        guard let change = review, issue == nil, !saving, model.enabled(.library) else { return }
        run { service in
            try service.apply(source: change.source.id, title: change.entry.text,
                              target: change.choice, digest: change.digest)
        }
    }

    private func undo(_ receipt: ReferenceService.Receipt) {
        guard !saving, model.enabled(.library) else { return }
        run { service in
            try service.undo(receipt)
            return nil
        }
    }

    private func run(_ action: @escaping @Sendable (ReferenceService) throws -> ReferenceService.Receipt?) {
        saving = true
        let service = ReferenceService(database: model.db)
        Task { @MainActor in
            defer { saving = false }
            do {
                receipt = try await Task.detached(priority: .userInitiated) { try action(service) }.value
                issue = nil
                review = nil
                focus = nil
                model.reload()
                await reload()
            } catch {
                issue = error.localizedDescription
                model.reload()
            }
        }
    }
}
