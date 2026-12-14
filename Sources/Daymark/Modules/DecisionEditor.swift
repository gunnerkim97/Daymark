import SwiftUI
import DaymarkCore

struct DecisionEditor: View {
    @EnvironmentObject private var model: Workspace
    @State private var draft: DecisionDraft
    @State private var preview: DecisionService.Preview?
    @State private var showNotes = false
    @State private var showTasks = false
    @State private var confirmDiscard = false
    @State private var error: String?
    @FocusState private var field: Field?
    private enum Field { case topic, title, reason }
    let initial: DecisionDraft

    init(_ draft: DecisionDraft, preview: DecisionService.Preview? = nil) {
        initial = draft
        _draft = State(initialValue: draft)
        _preview = State(initialValue: preview)
    }
    private var heading: String {
        if preview != nil { return "Check decision" }
        if draft.retired { return "Retire decision" }
        return draft.previousID == nil ? "New decision" : "Revise decision"
    }
    private var available: Bool {
        model.enabled(.library) && (draft.taskID == nil || model.enabled(.tasks) || draft.taskID == initial.taskID)
    }
    private var service: DecisionService { DecisionService(database: model.db) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(heading, systemImage: "checkmark.seal").font(.system(size: 19, weight: .semibold))
                Spacer()
                if let preview { InfoTag("Version \(preview.number)", color: .iris) }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if let preview { review(preview) } else { fields }
                }.padding(2).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Divider()
            HStack {
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Spacer()
                if preview == nil {
                    Button("Review", systemImage: "arrow.right", action: prepare)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                        .disabled(!available)
                        .help("Review before saving (⌘Return)")
                } else {
                    Button("Back") { preview = nil; error = nil }
                    Button("Record decision", systemImage: "checkmark", action: record)
                        .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                        .disabled(!available).help("Save the reviewed decision (⌘S)")
                }
            }
        }
        .padding(22).frame(width: 574, height: 552)
        .interactiveDismissDisabled(draft != initial)
        .onAppear { field = draft.previousID == nil ? .topic : draft.retired ? .reason : .title }
        .confirmationDialog("Discard your changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { model.modal = nil }
            Button("Keep editing", role: .cancel) {}
        }
    }

    @ViewBuilder private var fields: some View {
        if let previous = draft.previousID, let prior = model.item(Note.self, id: previous) {
            VStack(alignment: .leading, spacing: 6) {
                Text(draft.topic).font(.headline).foregroundStyle(.tide)
                Text(prior.title).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                if !draft.retired {
                    Button("Use previous wording") { draft.title = prior.title; field = .title }
                        .buttonStyle(.link).disabled(!draft.title.isEmpty)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(.canvas, in: RoundedRectangle(cornerRadius: 10))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Topic").font(.headline)
                TextField("e.g. Paper for the first edition", text: $draft.topic)
                    .focused($field, equals: .topic).onSubmit { field = .title }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(draft.retired ? "Decision being retired" : "What did you decide?").font(.headline)
            TextField("One sentence", text: $draft.title)
                .focused($field, equals: .title).onSubmit { field = .reason }
        }
        VStack(alignment: .leading, spacing: 6) {
            Text(draft.retired ? "Why does this no longer apply?" : "Why?").font(.headline)
            TextEditor(text: $draft.rationale).font(.body).scrollContentBackground(.hidden)
                .accessibilityLabel("Reasoning").focused($field, equals: .reason).frame(minHeight: 92).padding(6)
                .background(.paper, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(field == .reason ? Color.brand : .line))
        }
        if !draft.retired {
            HStack {
                Toggle("Review on", isOn: Binding(get: { draft.reviewOn != nil }, set: {
                    draft.reviewOn = $0 ? Planner().addingDays(7, to: Calendar.current.startOfDay(for: model.now)) : nil
                }))
                if draft.reviewOn != nil {
                    DatePicker("Review date", selection: Binding(get: { draft.reviewOn ?? model.now }, set: {
                        draft.reviewOn = Calendar.current.startOfDay(for: $0)
                    }), displayedComponents: .date).labelsHidden()
                }
            }
        }
        HStack {
            Button("Cite notes", systemImage: "doc.on.doc") { showNotes = true }
                .popover(isPresented: $showNotes) {
                    LibraryNotePicker(current: draft.previousID ?? draft.id, selection: chosenSources, limit: DecisionRecord.sourceLimit)
                }
            if model.enabled(.tasks) {
                Button(draft.taskID == nil ? "Link task" : "Change task", systemImage: "checkmark.circle") { showTasks = true }
                    .popover(isPresented: $showTasks) { LibraryTaskPicker(selection: $draft.taskID) }
            }
            Spacer()
            Text("\(draft.sources.count) of \(DecisionRecord.sourceLimit) sources").font(.callout).foregroundStyle(.mutedInk)
        }
        if model.enabled(.tasks), let taskID = draft.taskID {
            attachment(model.item(WorkItem.self, id: taskID)?.title ?? "Task unavailable", "checkmark.circle") { draft.taskID = nil }
        }
        ForEach(draft.sources) { source in
            let note = model.item(Note.self, id: source.id)
            attachment(note?.title ?? "Source unavailable", "doc.text", changed: note.map(source.matches) == false) {
                draft.sources.removeAll { $0.id == source.id }
            }
        }
    }

    private func attachment(_ text: String, _ symbol: String, changed: Bool = false, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(.tide)
            Text(text).lineLimit(2)
            Spacer()
            if changed { InfoTag("Changed", color: .amber) }
            IconButton("Remove link", "xmark", action: remove)
        }.padding(.horizontal, 9).background(.canvas, in: RoundedRectangle(cornerRadius: 8))
    }

    private var chosenSources: Binding<[UUID]> {
        Binding(get: { draft.sources.map(\.id) }, set: { ids in
            let saved = draft.sources
            draft.sources = ids.prefix(DecisionRecord.sourceLimit).compactMap { id in
                saved.first { $0.id == id } ?? model.item(Note.self, id: id).map(DecisionRecord.Source.init)
            }
        })
    }

    @ViewBuilder private func review(_ value: DecisionService.Preview) -> some View {
        if let old = value.prior {
            VStack(alignment: .leading, spacing: 6) {
                InfoTag(value.draft.retired ? "Retiring" : "Replacing", color: .amber)
                Text(old.title).font(.body).textSelection(.enabled)
                Text("The earlier reasoning and sources stay in History.").font(.callout).foregroundStyle(.mutedInk)
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
        }
        Text(value.draft.topic).font(.headline).foregroundStyle(.tide)
        Text(value.draft.title).font(.title3.bold()).textSelection(.enabled)
        if let date = value.draft.reviewOn {
            InfoTag("Review " + date.formatted(date: .long, time: .omitted), symbol: "calendar", color: .tide)
        }
        VStack(alignment: .leading, spacing: 7) {
            Text("Reasoning").font(.headline)
            Text(value.draft.rationale).lineSpacing(3).textSelection(.enabled)
        }
        if let title = value.taskTitle, model.enabled(.tasks) {
            Label(title, systemImage: "checkmark.circle").foregroundStyle(.brand)
        }
        if !value.sourceTitles.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cited notes").font(.headline)
                ForEach(Array(value.sourceTitles.enumerated()), id: \.offset) { _, title in
                    Label(title, systemImage: "doc.text").fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
        }
    }

    private func cancel() {
        if initial != draft { confirmDiscard = true } else { model.modal = nil }
    }
    private func prepare() {
        guard preview == nil, available else { return }
        do {
            preview = try service.preview(draft)
            error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func record() {
        guard let reviewed = preview, available else { return }
        do {
            let receipt = try service.apply(reviewed)
            model.reload()
            model.openDecisions(receipt.note.id)
            model.toast(reviewed.draft.retired ? "Decision retired" : "Decision recorded") { [weak model] in
                guard let model else { return }
                do {
                    try DecisionService(database: model.db).undo(receipt)
                    model.reload()
                    if model.location.section == .decisionLog, model.selection == receipt.note.id {
                        model.openDecisions(reviewed.prior?.id)
                    }
                } catch { model.report(error) }
            }
        } catch {
            self.error = error.localizedDescription
            preview = nil
        }
    }
}
