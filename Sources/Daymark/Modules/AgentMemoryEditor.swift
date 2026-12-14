import SwiftUI
import DaymarkCore

private extension MemoryClass {
    var suggestedPredicate: String {
        switch self {
        case .semantic: "uses"
        case .episodic: "completed"
        case .procedural: "works by"
        case .preference: "prefers"
        case .decision: "decided"
        case .negative: "failed because"
        case .prospective: "plans to"
        }
    }

    var sessionPrompt: String {
        switch self {
        case .semantic: "What did you learn?"
        case .episodic: "What happened during this run?"
        case .procedural: "Which approach worked?"
        case .preference: "What should future sessions favor?"
        case .decision: "Which choice did you make?"
        case .negative: "What blocked this attempt?"
        case .prospective: "What should happen next?"
        }
    }
}

struct AgentHandoffEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let review: AgentHandoffReview
    @State private var subject: String
    @State private var predicate: String
    @State private var category: MemoryClass
    @State private var object = ""
    @State private var details = ""
    @State private var negated = false
    @State private var passage: AgentHandoffReview.Passage?
    @State private var choose = false
    @State private var stale = false
    @State private var error: String?

    init(review: AgentHandoffReview) {
        self.review = review
        let kind: MemoryClass = review.failed ? .negative : .episodic
        _category = State(initialValue: kind)
        _subject = State(initialValue: review.projectName ?? "")
        _predicate = State(initialValue: kind.suggestedPredicate)
    }

    private var valid: Bool {
        !stale && object.count <= 400 &&
            [subject, predicate, object].allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Propose an outcome").font(.title2.bold())
                Spacer()
                InfoTag("Needs review", symbol: "clock", color: .amber)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    source
                    fields
                    Text(passage == nil
                         ? "Saves your text and the run ID locally. Review the proposal in Memory before agents can use it."
                         : "Saves your text, the run ID and a copy of this quote. The proposal stays in Memory until removed, even if you delete the run.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 3)
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save proposal", systemImage: "tray.and.arrow.down", action: save)
                    .buttonStyle(.borderedProminent).disabled(!valid).keyboardShortcut(.return, modifiers: .command)
                    .help("Save for human review (⌘↩)")
            }
        }.padding(22).frame(width: 520, height: 546)
            .onChange(of: model.revision) {
                let current = try? AgentService(database: model.db).handoffReview(review.runID)
                if current != review {
                    stale = true
                    choose = false
                    passage = nil
                    error = "This source or its permissions changed. Reopen the handoff."
                }
            }
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                Label(review.projectName ?? "General memory", systemImage: review.projectID == nil ? "tray" : "folder")
                    .font(.headline).lineLimit(1).help(review.projectName ?? "Outside project briefings")
                Spacer(minLength: 0)
                if !review.passages.isEmpty, !stale {
                    Button(passage == nil ? "Use passage" : "Change passage", systemImage: "quote.opening") { choose = true }
                        .popover(isPresented: $choose) {
                            AgentPassagePicker(passages: review.passages) { apply($0) }
                        }
                }
            }
            if let passage {
                HStack {
                    Text(verbatim: passage.evidence.location).font(.callout).foregroundStyle(.tide).monospacedDigit()
                    Spacer()
                    Button("Remove citation") { self.passage = nil }.buttonStyle(.link)
                }
                Text(verbatim: passage.evidence.quote).font(.callout)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } else {
                Text(review.passages.isEmpty
                     ? "Write an outcome in your own words. To cite an excerpt, approve this run in Memory first."
                     : "Choose a passage to prefill a draft, or write your own outcome without a citation.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 11) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text("Kind")
                    Picker("Kind", selection: $category) {
                        ForEach(MemoryClass.allCases, id: \.self) { kind in Text(kind.sessionLabel).tag(kind) }
                    }.labelsHidden().frame(width: 175)
                        .onChange(of: category) { old, next in
                            if predicate == old.suggestedPredicate { predicate = next.suggestedPredicate }
                        }
                }
                GridRow {
                    Text("Subject")
                    TextField("Person, project or topic", text: $subject).accessibilityLabel("Subject")
                }
                GridRow {
                    Text("Relationship")
                    HStack(spacing: 10) {
                        TextField("Relationship", text: $predicate)
                        Toggle("Negate", isOn: $negated).toggleStyle(.checkbox)
                            .help("Mark the relationship as untrue")
                    }
                }
            }
            HStack {
                Text(category.sessionPrompt).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Text("\(object.count) / 400").font(.callout).monospacedDigit()
                    .foregroundStyle(object.count > 400 ? Color.coral : .mutedInk)
                    .accessibilityLabel("\(object.count) of 400 characters")
            }
            TextField("Short outcome", text: $object, axis: .vertical).lineLimit(2...5)
            TextField("Reason or context (optional)", text: $details, axis: .vertical).lineLimit(1...4)
        }.textFieldStyle(.roundedBorder).panel(padding: 14)
    }

    private func apply(_ next: AgentHandoffReview.Passage) {
        // Keep edits when changing the citation on an existing draft.
        if object.isEmpty || (object == passage?.object && subject == passage?.subject && predicate == passage?.predicate) {
            subject = next.subject
            predicate = next.predicate
            object = next.object
            category = next.category
            negated = next.negated
        }
        passage = next
        choose = false
    }

    private func save() {
        guard valid else { return }
        do {
            try AgentService(database: model.db).proposeHandoff(review, subject: subject, predicate: predicate,
                                                               object: object, category: category, details: details,
                                                               negated: negated, passageID: passage?.id)
            dismiss()
            model.reload()
            model.toast("Proposal saved for review in Memory")
        } catch { self.error = error.localizedDescription }
    }
}

private struct AgentPassagePicker: View {
    let passages: [AgentHandoffReview.Passage]
    let select: (AgentHandoffReview.Passage) -> Void
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Approved excerpts").font(.headline)
            TextField("Find a passage", text: $search).textFieldStyle(.roundedBorder)
            let results = passages.filter { search.isEmpty || $0.evidence.quote.localizedStandardContains(search) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    if results.isEmpty { Text("No matching passages").foregroundStyle(.mutedInk) }
                    ForEach(results) { entry in
                        Button { select(entry) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    InfoTag(entry.category.sessionLabel, color: entry.category.sessionColor, dense: true)
                                    Spacer()
                                    Text(entry.evidence.location).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                                }
                                Text(verbatim: entry.evidence.quote).lineLimit(3).multilineTextAlignment(.leading)
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(entry.evidence.quote)
                        Divider()
                    }
                }.padding(.horizontal, 3)
            }
        }.padding(16).frame(width: 380, height: 340)
    }
}
