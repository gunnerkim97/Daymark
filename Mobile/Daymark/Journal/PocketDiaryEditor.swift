import SwiftUI

struct PocketDiaryEditor: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var draft: DiaryDraft
    @State private var checkpoint: DiaryEntry
    @State private var closed = false
    @State private var discard = false
    @State private var ideas = false
    @State private var conflict: Conflict?
    @State private var problem: String?
    @FocusState private var writing: Bool

    private struct Conflict: Identifiable {
        let id = UUID()
        let saved: DiaryEntry?
    }

    init(draft: DiaryDraft) {
        _draft = State(initialValue: draft)
        _checkpoint = State(initialValue: draft.entry)
    }

    private var pending: Bool { draft.entry != checkpoint }
    private var hasDraft: Bool { pending || draft.revision != nil }
    private var day: Date? { DiaryDay.date(draft.entry.dayKey) }
    private var status: String {
        if pending { return "Unsaved changes" }
        if draft.revision != nil { return "Draft on this device" }
        return draft.entry.revision == nil ? "New entry" : "Saved entry"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $draft.entry.title, axis: .vertical)
                        .font(.title2.weight(.semibold))
                    TextField("What stands out about this day?", text: $draft.entry.text, axis: .vertical)
                        .lineLimit(8...24).focused($writing)
                } header: {
                    Label(status, systemImage: hasDraft ? "pencil" : "book.closed")
                        .textCase(nil).foregroundStyle(.purple)
                } footer: {
                    if hasDraft { Text("Close to keep this draft here. Save to update the entry for this day.") }
                }
                if let day {
                    Section {
                        Button("Writing ideas", systemImage: "lightbulb") { writing = false; ideas = true }
                            .tint(.purple)
                            .sheet(isPresented: $ideas) {
                                PocketDiaryIdeas(day: day, insert: insert)
                            }
                    } footer: {
                        Text("Suggestions use records on this device. Choose a line to add it to the draft.")
                    }
                }
                if !draft.entry.links.isEmpty { links }
                if hasDraft {
                    Section {
                        Button("Discard draft", role: .destructive) { discard = true }
                            .confirmationDialog("Discard this draft? A saved entry stays intact.",
                                                isPresented: $discard, titleVisibility: .visible) {
                                Button("Discard draft", role: .destructive, action: removeDraft)
                            }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(day?.formatted(date: .abbreviated, time: .omitted) ?? draft.entry.dayKey)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).keyboardShortcut("s").disabled(!draft.entry.hasWords || !hasDraft)
                }
            }
            .task(id: draft.entry) {
                guard pending else { return }
                do { try await Task.sleep(for: .milliseconds(450)) } catch { return }
                persist()
            }
            .onChange(of: phase) { _, phase in if phase != .active { persist() } }
            .sheet(item: $conflict, onDismiss: { if closed { dismiss() } }) { comparison in
                PocketDiaryComparison(saved: comparison.saved, draft: draft.entry) { combine in
                    try commit(draft.resolving(against: comparison.saved, combine: combine))
                    conflict = nil
                }
            }
            .alert("Couldn’t update diary", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                if pending && draft.revision != nil {
                    Button("Keep separate draft") {
                        draft = DiaryDraft(draft.entry)
                        close()
                    }
                }
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
        }
        .interactiveDismissDisabled(pending)
        .privacySensitive()
    }

    private var links: some View {
        Section {
            ForEach(draft.entry.links) { link in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(sourceTitle(link)).lineLimit(2)
                        Text(link.dayKey).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Remove link", systemImage: "xmark.circle") {
                        draft.entry.links.removeAll { $0.id == link.id }
                    }
                    .buttonStyle(.borderless).labelStyle(.iconOnly)
                    .accessibilityLabel("Remove link to \(sourceTitle(link)) for \(link.dayKey)")
                }
            }
        } header: {
            Text("Linked sources")
        } footer: {
            Text("Removing a link leaves your words in place.")
        }
    }

    private func sourceTitle(_ link: DiaryLink) -> String {
        switch link.kind {
        case .completed, .planned:
            return store.tasks.first { $0.id == link.sourceID }?.title ?? link.kind.rawValue.capitalized
        case .focus:
            return store.sessions.first { $0.id == link.sourceID }?.title ?? "Focus"
        case .entry:
            return store.journal.first { $0.id == link.sourceID }?.heading ?? "Diary"
        case .nextStep: return "Next step"
        case .highlight, .intention: return link.kind.rawValue.capitalized
        }
    }

    private func insert(_ moment: DiaryMoment, paragraph: String) throws {
        guard try moment.matchesCurrent(in: store.database) else {
            throw DaymarkError("This source changed. Reopen Writing ideas to review it.")
        }
        if let old = draft.entry.links.first(where: { $0.id == moment.link.id }), old != moment.link {
            throw DaymarkError("This source was edited after you linked it. Review your text and remove the earlier link before adding it again.")
        }
        try draft.entry.append(paragraph, sources: [moment.link])
    }

    private func persist() {
        guard !closed, pending else { return }
        do {
            draft = try draft.checkpoint(in: store.database)
            checkpoint = draft.entry
        } catch { problem = error.localizedDescription }
    }

    private func close() {
        persist()
        guard !pending else { return }
        closed = true
        dismiss()
    }

    private func removeDraft() {
        do {
            try draft.discard(in: store.database)
            closed = true
            dismiss()
        } catch { problem = error.localizedDescription }
    }

    private func save() {
        do {
            let current = try store.database.get(DiaryEntry.self, id: draft.entry.id)
            if current?.revision != draft.entry.revision {
                conflict = Conflict(saved: current)
            } else {
                try commit(draft)
                dismiss()
            }
        } catch { problem = error.localizedDescription }
    }

    private func commit(_ candidate: DiaryDraft) throws {
        _ = try candidate.commit(in: store.database)
        closed = true
        store.attempt { try store.refresh() }
    }
}

private struct PocketDiaryComparison: View {
    @Environment(\.dismiss) private var dismiss
    let saved: DiaryEntry?
    let draft: DiaryEntry
    let resolve: (Bool) throws -> Void
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if saved != nil {
                        Button("Keep both") { save(combine: true) }
                        Button("Replace saved entry", role: .destructive) { save(combine: false) }
                    } else {
                        Button("Save as a new entry") { save(combine: false) }
                    }
                } footer: {
                    Text(saved == nil ? "The entry you opened was removed." : "Keep both appends this draft to the latest version.")
                }
                if let saved { words("Latest saved entry", saved) }
                words("Your draft", draft)
            }
            .navigationTitle("Compare versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Keep editing") { dismiss() } }
            }
            .alert("Couldn’t save entry", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("Keep editing") { dismiss() }
            } message: { Text(problem ?? "") }
        }
        .privacySensitive()
    }

    private func save(combine: Bool) {
        do { try resolve(combine) }
        catch { problem = error.localizedDescription }
    }

    private func words(_ label: String, _ entry: DiaryEntry) -> some View {
        Section(label) {
            if !entry.title.isEmpty { Text(entry.title).font(.headline).textSelection(.enabled) }
            if !entry.text.isEmpty { Text(entry.text).textSelection(.enabled) }
        }
    }
}
