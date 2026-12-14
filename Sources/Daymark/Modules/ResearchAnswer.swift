import SwiftUI
import DaymarkCore

struct ResearchDraft: Identifiable {
    let id = UUID()
    var question: ResearchQuestion
    var notes: [UUID: Note]
    var text: String
    var remapped = 0
    var changed = Set<UUID>()
    var origin: String?

    init(question: ResearchQuestion, notes: [UUID: Note], answer: Note? = nil, run: AgentRun? = nil) throws {
        self.question = question
        self.notes = Self.sources(for: question, notes: notes)
        if let answer {
            let revision = try ResearchRevision(answer: answer, question: question, notes: notes)
            text = revision.text
            remapped = revision.remapped
            changed = revision.changed
            if !revision.recognized, revision.uncertain > 0 { origin = "Earlier draft" }
        } else if let run {
            text = try ResearchRevision.unverified(run.output) + "\n\nDrafted with " + run.agent
                + (run.model.isEmpty ? "" : " using " + run.model)
            origin = "Agent draft"
        } else { text = "" }
    }

    static func sources(for question: ResearchQuestion, notes: [UUID: Note]) -> [UUID: Note] {
        var subset: [UUID: Note] = [:]
        for id in question.sourceIDs { subset[id] = notes[id] }
        return subset
    }

    mutating func refresh(_ db: Database) throws {
        guard let current = try db.get(ResearchQuestion.self, id: question.id) else {
            throw DaymarkError("The question was removed. Copy your draft before closing.")
        }
        var latest: [UUID: Note] = [:]
        for id in current.sourceIDs { latest[id] = try db.get(Note.self, id: id) }
        let revision = try ResearchRevision(text: text, previous: question, priorNotes: notes,
                                            question: current, notes: latest)
        question = current
        notes = latest
        text = revision.text
        remapped = revision.remapped
        changed.formUnion(revision.changed)
    }

    func source(for mark: ResearchCitations.Mark) -> Note? {
        guard !mark.unresolved, mark.number > 0, mark.number <= question.sourceIDs.count else { return nil }
        return notes[question.sourceIDs[mark.number - 1]]
    }
}

struct ResearchAnswer: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ResearchDraft
    @State private var scanned: ResearchCitations?
    @State private var include = true
    @State private var problem: String?
    @State private var discard = false
    @State private var review: Bool
    @State private var reading: Note?
    @State private var saveIssue = false
    @State private var onlyIssues = false
    @FocusState private var writing: Bool

    init(draft: ResearchDraft, reviewing: Bool = false) {
        _draft = State(initialValue: draft)
        _review = State(initialValue: reviewing || draft.remapped > 0 || !draft.changed.isEmpty || draft.text.contains("[?"))
    }

    var body: some View {
        let scan = scanned?.text == draft.text ? scanned : nil
        let missing = scan?.marks.filter { draft.source(for: $0) == nil }.count ?? 0
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(draft.question.synthesisID == nil ? "Write an answer" : "Revise answer")
                    .font(.system(size: 19, weight: .semibold)).tracking(-0.3)
                if let origin = draft.origin { InfoTag(origin, color: .iris, dense: true) }
                Spacer()
                Picker("View", selection: $review) {
                    Text("Draft").tag(false)
                    Text("Citations").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 178)
            }
            Text(draft.question.title).fontWeight(.medium).lineLimit(2).help(draft.question.title)
            if review {
                if let scan { citations(scan, missing: missing) }
                else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            } else { editor }
            if let problem {
                HStack {
                    Text(problem).font(.callout).foregroundStyle(.coral).lineLimit(3).help(problem)
                    if saveIssue {
                        Spacer()
                        Button("Refresh sources") { refresh() }.fixedSize()
                    }
                }
            }
            Divider()
            HStack(spacing: 9) {
                if scan?.overflow == true {
                    Text("Limit of 2,000 citations").foregroundStyle(.coral)
                } else if missing > 0 {
                    Button { review = true; onlyIssues = true } label: {
                        InfoTag("\(missing) to resolve", symbol: "exclamationmark.triangle", color: .amber)
                    }.buttonStyle(.plain)
                } else if let count = scan?.marks.count {
                    Button { review = true } label: {
                        InfoTag(count == 1 ? "1 citation" : "\(count) citations", symbol: "quote.opening", color: .tide)
                    }.buttonStyle(.plain).help("Check the numbered references in this draft")
                }
                Spacer()
                Button("Cancel") {
                    if draft.text.isEmpty { dismiss() } else { discard = true }
                }.keyboardShortcut(.cancelAction)
                Button("Save answer") { save() }
                    .keyboardShortcut("s")
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              scan?.overflow != false || missing > 0)
            }
        }.padding(20).frame(width: 557, height: 508).foregroundStyle(.ink).tint(.brand)
            .task(id: draft.text) {
                let value = draft.text
                if value.utf8.count > 8192 {
                    do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
                }
                let parsed = await Task.detached(priority: .userInitiated) { ResearchCitations(value) }.value
                if !Task.isCancelled, value == draft.text { scanned = parsed }
            }
            .onChange(of: review, initial: true) { writing = !review }
            .onChange(of: missing) { if missing == 0 { onlyIssues = false } }
            .sheet(item: $reading) { note in
                ResearchEvidence(note: note, highlights: draft.question.highlights.filter { $0.sourceID == note.id })
            }
            .confirmationDialog("Discard this answer?", isPresented: $discard) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep writing", role: .cancel) {}
            }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextEditor(text: $draft.text).font(.system(size: 14)).scrollContentBackground(.hidden)
                .focused($writing).padding(9).frame(minHeight: 114, maxHeight: .infinity)
                .background(.paper, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("Your answer")
            if !draft.question.highlights.isEmpty { Toggle("Append highlights", isOn: $include) }
            HStack {
                Text("Sources").font(.headline)
                Spacer()
                Text("A new Library note keeps earlier versions intact.").font(.callout).foregroundStyle(.mutedInk)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(draft.question.sourceIDs.enumerated()), id: \.element) { index, id in
                        let note = draft.notes[id]
                        HStack(spacing: 8) {
                            InfoTag("[\(index + 1)]", color: .tide, dense: true)
                            Button { reading = note } label: {
                                Text(note?.title ?? "Source removed").lineLimit(1).contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(note == nil)
                            if draft.changed.contains(id) { InfoTag("Edited", color: .amber, dense: true) }
                            Spacer()
                            Button("Cite") {
                                draft.text += " [\(index + 1)]"
                                writing = true
                            }.disabled(note == nil).help("Append this citation to the draft")
                        }.frame(height: 26)
                    }
                }
            }.frame(height: min(91, CGFloat(max(1, draft.question.sourceIDs.count)) * 32))
        }
    }

    private func citations(_ scan: ResearchCitations, missing: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                let count = Set(scan.marks.compactMap { draft.source(for: $0)?.id }).count
                InfoTag(count == 1 ? "1 source cited" : "\(count) sources cited", symbol: "books.vertical", color: .tide)
                if draft.remapped > 0 { InfoTag("\(draft.remapped) renumbered", color: .iris) }
                Spacer()
                if missing > 0 { Toggle("Unresolved", isOn: $onlyIssues).toggleStyle(.button) }
            }
            if scan.marks.isEmpty {
                EmptyPanel("No numbered citations", symbol: "quote.opening",
                           message: "Choose Cite beside a source in Draft to append its number.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(missing > 0 ? "Choose a source for each unresolved number or remove the marker." :
                    "Open a source to check whether it supports the claim. Matching numbers can’t confirm this.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(onlyIssues && missing > 0 ? scan.marks.filter { draft.source(for: $0) == nil } : scan.marks) { mark in
                            CitationCard(mark: mark, scan: scan, draft: draft, read: { reading = $0 }) { number in
                                guard scan.text == draft.text else { return }
                                do { draft.text = try scan.replacing(mark, with: number) }
                                catch { problem = error.localizedDescription }
                            }
                        }
                    }.padding(.trailing, 3)
                }
            }
        }
    }

    private func refresh() {
        do {
            try draft.refresh(model.db)
            review = true
            saveIssue = false
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func save() {
        do {
            try ResearchService(database: model.db).synthesize(
                draft.text, for: draft.question, includeHighlights: include,
                reviewedSources: draft.notes.mapValues(ResearchBibliography.fingerprint))
            model.reload()
            dismiss()
            model.toast("Answer saved to Library")
        } catch {
            saveIssue = true
            problem = error.localizedDescription
        }
    }
}
