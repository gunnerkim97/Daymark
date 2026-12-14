import SwiftUI
import DaymarkCore

struct RehearsalDraft: Identifiable {
    enum Style { case question, blank }

    let id = UUID()
    let original: RehearsalCard?
    var deck: String
    var question: String
    var answer: String
    var passage: RehearsalPassage?
    var blank: NSRange
    var style: Style
    var initialNote: Note?
    var chooseSource: Bool
    var warning: String?

    init(original: RehearsalCard? = nil, deck: String = "General",
         passage: RehearsalPassage? = nil, initialNote: Note? = nil, chooseSource: Bool = false) {
        self.original = original
        self.deck = original?.prompt.deck ?? deck
        self.question = original?.prompt.front ?? ""
        self.answer = original?.prompt.answer ?? passage?.quote ?? ""
        self.passage = original?.prompt.passage ?? passage
        self.blank = original?.prompt.blank?.nsRange ?? NSRange(location: 0, length: 0)
        self.style = original?.prompt.blank != nil || passage != nil ? .blank : .question
        self.initialNote = initialNote
        self.chooseSource = chooseSource
    }

    init(highlight: ResearchHighlight, note: Note) {
        do { self.init(passage: try RehearsalPassage(highlight, in: note)) }
        catch {
            self.init(initialNote: note)
            warning = error.localizedDescription
        }
    }

    mutating func replace(with next: RehearsalPassage?) {
        let wasEmpty = passage == nil && question.isEmpty && answer.isEmpty
        let sameText = next.flatMap { selected in passage.map { $0.quote.utf8.elementsEqual(selected.quote.utf8) } } == true
        if !sameText {
            if style == .blank, passage != nil, let existing = try? prompt() {
                // Preserve authored words when converting to a standalone card.
                question = existing.front
                answer = existing.answer
                if let next { question = ""; answer = next.quote }
            } else if let next, answer.isEmpty || answer == passage?.quote {
                answer = next.quote
            }
            blank = NSRange(location: 0, length: 0)
        }
        passage = next
        if next == nil { style = .question }
        else if wasEmpty { style = .blank }
    }

    func prompt() throws -> RehearsalPrompt {
        if style == .blank, let passage {
            return try RehearsalPrompt(deck: deck, passage: passage, blank: blank)
        }
        return try RehearsalPrompt(deck: deck, question: question, answer: answer, passage: passage)
    }
}

struct RehearsalEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    private enum Stage { case compose, choose, select }
    @State private var draft: RehearsalDraft
    @State private var stage: Stage
    @State private var chosen: Note?
    @State private var selection = NSRange(location: 0, length: 0)
    @State private var issue: String?
    @State private var search = ""
    @State private var confirm = false
    @State private var sourceCheck: SourceCheck?
    @State private var checking: Stamp?
    @FocusState private var asking: Bool
    private let initial: RehearsalDraft
    private let saved: (RehearsalCard) -> Void

    private struct Stamp: Equatable {
        let revision: Int
        let passage: RehearsalPassage?
    }

    private struct SourceCheck {
        let verified: Bool
        let current: Note?
        let replacement: RehearsalPassage?
    }

    init(_ draft: RehearsalDraft, saved: @escaping (RehearsalCard) -> Void = { _ in }) {
        initial = draft
        _draft = State(initialValue: draft)
        _chosen = State(initialValue: draft.initialNote)
        _stage = State(initialValue: draft.initialNote != nil ? .select : draft.chooseSource ? .choose : .compose)
        _issue = State(initialValue: draft.warning)
        self.saved = saved
    }

    private var stamp: Stamp { Stamp(revision: model.revision, passage: draft.passage) }
    private var pending: Bool { draft.original?.pending == true }
    private var title: String {
        if stage == .choose { return "Choose a source" }
        if stage == .select { return "Select a passage" }
        if pending { return "Review proposed card" }
        return draft.original == nil ? "New study card" : "Edit study card"
    }
    private var action: String { pending ? "Approve card" : draft.original == nil ? "Add card" : "Save changes" }
    private var canSave: Bool {
        model.enabled(.rehearsal) && (try? draft.prompt()) != nil &&
            (draft.passage == nil || (checking == stamp && sourceCheck?.verified == true))
    }
    private var unsaved: Bool {
        draft.deck != initial.deck || draft.question != initial.question || draft.answer != initial.answer ||
            draft.passage != initial.passage || draft.blank != initial.blank || draft.style != initial.style
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(title).font(.system(size: 19, weight: .semibold))
                Spacer()
                if stage == .compose, draft.passage != nil {
                    Picker("Card style", selection: $draft.style) {
                        Text("Question").tag(RehearsalDraft.Style.question)
                        Text("Hide phrase").tag(RehearsalDraft.Style.blank)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                }
            }
            switch stage {
            case .compose: compose
            case .choose:
                RehearsalSources { note in
                    chosen = note
                    selection = NSRange(location: 0, length: 0)
                    stage = .select
                    issue = nil
                } highlight: { mark, note in
                    do { apply(try RehearsalPassage(mark, in: note)) }
                    catch { issue = error.localizedDescription }
                }
            case .select:
                if let chosen { select(chosen) }
            }
            if let issue {
                Text(issue).lineLimit(3).foregroundStyle(.coral).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack(spacing: 10) {
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                if stage != .compose {
                    Button("Back", systemImage: "chevron.left") {
                        stage = stage == .select && model.enabled(.library) ? .choose : .compose
                        issue = nil
                    }
                }
                Spacer()
                if stage == .compose {
                    Button(action, action: save).keyboardShortcut("s", modifiers: .command)
                        .buttonStyle(.borderedProminent).disabled(!canSave)
                        .help("Save this study card (⌘S)")
                } else if stage == .select {
                    Button("Use passage") {
                        guard let chosen else { return }
                        do { apply(try RehearsalPassage(chosen, range: selection)) }
                        catch { issue = error.localizedDescription }
                    }.keyboardShortcut(.defaultAction).disabled(selection.length == 0 || selection.length > 4800)
                }
            }
        }.padding(22).frame(width: 552, height: 493)
            .task(id: stamp) { await verify(stamp) }
            .onChange(of: draft.style, initial: true) {
                asking = stage == .compose && draft.style == .question && draft.question.isEmpty
                if draft.style == .question { issue = nil }
            }
            .confirmationDialog("Discard your edits?", isPresented: $confirm, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
    }

    private var compose: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Text("Deck").font(.headline)
                    TextField("Deck name", text: $draft.deck).textFieldStyle(.roundedBorder)
                    let decks = Set(model.items(RehearsalCard.self).map(\.prompt.deck)).sorted()
                    if !decks.isEmpty {
                        Menu("Choose deck") {
                            ForEach(decks, id: \.self) { name in
                                Button(name) { draft.deck = name }
                            }
                        }.fixedSize()
                    }
                    if draft.passage == nil && model.enabled(.library) {
                        Button("Add passage…", systemImage: "text.quote") { stage = .choose; issue = nil }.fixedSize()
                    }
                }
                if let passage = draft.passage { source(passage) }
                if draft.style == .question {
                    textFields
                } else if let sourceCheck, sourceCheck.verified {
                    preview
                }
            }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var textFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Question").font(.headline)
            TextField("What do you want to recall?", text: $draft.question, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...6).focused($asking)
            Text("Answer").font(.headline).padding(.top, 5)
            TextField("Write the answer to reveal", text: $draft.answer, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(3...8)
            if !draft.deck.isEmpty && !draft.question.isEmpty && !draft.answer.isEmpty {
                validation
            } else if draft.deck.isEmpty {
                Text("Give the deck a name.").font(.callout).foregroundStyle(.mutedInk)
            }
        }
    }

    @ViewBuilder private var validation: some View {
        if case .failure(let error) = Result(catching: draft.prompt) {
            Text(error.localizedDescription).font(.callout).foregroundStyle(.coral)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func source(_ passage: RehearsalPassage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                RehearsalPassageLabel(source: passage)
                Spacer(minLength: 0)
                if sourceCheck?.verified == true { RehearsalSourceButton(passage: passage) }
                if model.enabled(.library) {
                    Button("Change…") { stage = .choose; issue = nil }.fixedSize()
                }
                if !pending, sourceCheck?.verified == true {
                    IconButton("Keep a standalone question without the source", "xmark.circle") { apply(nil) }
                }
            }
            if checking != stamp || sourceCheck == nil {
                ProgressView().controlSize(.small)
            } else if let sourceCheck, !sourceCheck.verified {
                repair(passage, sourceCheck)
            } else if draft.style == .blank {
                ResearchText(text: passage.quote, highlights: [], selected: $draft.blank)
                    .id(passage.version + String(passage.range.location))
                    .padding(5).frame(height: 80).background(.canvas, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.line))
                Text("Select the word or phrase to hide in the passage above.")
                    .font(.callout).foregroundStyle(.mutedInk)
            } else {
                Text(verbatim: passage.quote).lineLimit(4).foregroundStyle(.mutedInk).textSelection(.enabled)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Question preview").font(.headline)
            if let prompt = try? draft.prompt() {
                RehearsalQuestion(prompt: prompt).fixedSize(horizontal: false, vertical: true)
            } else if draft.blank.length > 0 {
                validation
            } else {
                Text("A blank will replace your selection.").foregroundStyle(.mutedInk)
            }
        }
    }

    private func repair(_ passage: RehearsalPassage, _ status: SourceCheck) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(status.current == nil ? "Source missing" : "Source changed", systemImage: "exclamationmark.triangle")
                .font(.headline).foregroundStyle(.amber)
            Text("Saved passage").font(.caption).foregroundStyle(.mutedInk)
            Text(verbatim: passage.quote).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if model.enabled(.library), let note = status.current {
                Divider()
                if let next = status.replacement {
                    RehearsalPassageLabel(source: next)
                    Text("This passage appears once in the current note. Check it in context before saving.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        RehearsalSourceButton(passage: next)
                        Button("Use current passage") { apply(next) }
                    }
                } else {
                    Text("There’s no unique match in the current note. Choose the passage that supports this card.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    Button("Select new passage…") {
                        chosen = note
                        selection = NSRange(location: 0, length: 0)
                        stage = .select
                        issue = nil
                    }
                }
            }
            if !pending {
                Button("Keep as standalone question") { apply(nil) }
            }
        }
    }

    private func select(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(note.title).font(.headline).lineLimit(2)
            HStack(spacing: 8) {
                TextField("Find in source", text: $search).textFieldStyle(.roundedBorder)
                    .onSubmit { find(in: note) }
                Button("Find next", systemImage: "magnifyingglass") { find(in: note) }
                    .keyboardShortcut("g", modifiers: .command)
                    .disabled(search.isEmpty)
            }
            ResearchText(text: note.body, highlights: [], selected: $selection)
                .padding(7).background(.paper, in: RoundedRectangle(cornerRadius: 11))
            Text("Select up to 1,200 characters from the original text. You’ll choose what to hide next.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func find(in note: Note) {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        let text = note.body
        let start = Range(selection, in: text)?.upperBound ?? text.startIndex
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        guard let next = text.range(of: term, options: options, range: start..<text.endIndex) ??
                text.range(of: term, options: options) else {
            issue = "No matching text in this note."
            return
        }
        issue = nil
        selection = NSRange(next, in: text)
    }

    private func apply(_ passage: RehearsalPassage?) {
        draft.replace(with: passage)
        search = ""
        issue = nil
        stage = .compose
    }

    private func verify(_ target: Stamp) async {
        guard let passage = target.passage else { sourceCheck = nil; checking = target; return }
        let note = model.item(Note.self, id: passage.noteID)
        let check = await Task.detached(priority: .userInitiated) {
            let valid = note.map(passage.matches) ?? false
            return SourceCheck(verified: valid, current: note, replacement: valid ? nil : note.flatMap(passage.relocated))
        }.value
        guard !Task.isCancelled, target == stamp else { return }
        sourceCheck = check
        checking = target
    }

    private func cancel() {
        if unsaved { confirm = true } else { dismiss() }
    }

    private func save() {
        guard canSave else { return }
        do {
            let prompt = try draft.prompt()
            let change = try model.editRehearsal({ try $0.save(prompt, replacing: draft.original) },
                                                 message: pending ? "Card approved" : draft.original == nil ? "Card added" : "Card updated")
            dismiss()
            if let card = change.after { saved(card) }
        } catch { issue = error.localizedDescription; model.reload() }
    }
}

private struct RehearsalSources: View {
    @EnvironmentObject private var model: Workspace
    @State private var query = ""
    @State private var highlights = false
    let select: (Note) -> Void
    let highlight: (ResearchHighlight, Note) -> Void

    var body: some View {
        VStack(spacing: 12) {
            if model.enabled(.research) {
                Picker("Source type", selection: $highlights) {
                    Text("Notes").tag(false)
                    Text("Research highlights").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
            }
            TextField(highlights ? "Find a passage" : "Find a note by title", text: $query)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    if highlights && model.enabled(.research) { passages }
                    else if model.enabled(.library) { notes }
                }
            }
        }
    }

    @ViewBuilder private var notes: some View {
        let matches = model.items(Note.self).filter {
            !$0.body.isEmpty && (query.isEmpty || $0.title.localizedStandardContains(query))
        }
        if matches.isEmpty { Text("No matching notes with text.").foregroundStyle(.mutedInk) }
        ForEach(matches) { note in
            Button { select(note) } label: {
                HStack(spacing: 9) {
                    Image(systemName: "doc.text").foregroundStyle(.tide)
                    Text(note.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    Text(note.updatedAt.formatted(date: .abbreviated, time: .omitted)).font(.callout).foregroundStyle(.mutedInk)
                    Image(systemName: "chevron.right").imageScale(.small)
                }.padding(10).background(.paper, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var passages: some View {
        let notes = Dictionary(uniqueKeysWithValues: model.items(Note.self).map { ($0.id, $0) })
        let rows = model.items(ResearchQuestion.self).flatMap { $0.highlights.reversed() }.filter {
            notes[$0.sourceID] != nil && (query.isEmpty || $0.quote.localizedStandardContains(query) ||
                $0.sourceTitle.localizedStandardContains(query))
        }
        if rows.isEmpty { Text("No matching highlights with a saved note.").foregroundStyle(.mutedInk) }
        ForEach(rows) { mark in
            if let note = notes[mark.sourceID] {
                Button { highlight(mark, note) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(mark.quote).lineLimit(3).multilineTextAlignment(.leading)
                        Label(mark.sourceTitle, systemImage: "highlighter").foregroundStyle(.amber).lineLimit(1).font(.callout)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).background(.paper, in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}
