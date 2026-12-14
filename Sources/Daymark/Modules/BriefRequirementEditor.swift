import DaymarkCore
import SwiftUI

struct BriefRequirementEditor: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading
    let action: BriefDesk.Form

    @State private var wording = ""
    @State private var name = ""
    @State private var named = false
    @State private var selected: UUID?
    @State private var error: String?
    @FocusState private var focused: Bool

    init(reading: BriefReading, action: BriefDesk.Form) {
        self.reading = reading
        self.action = action
        switch action {
        case .edit(let id):
            _wording = State(initialValue: reading.review.row(id)?.text ?? "")
            _name = State(initialValue: reading.review.row(id)?.deliverable ?? "")
        case .question(let id):
            if let item = reading.review.row(id) {
                _wording = State(initialValue: item.question ?? item.suggestedQuestion)
            }
        case .rename:
            _wording = State(initialValue: reading.review.title)
        default: break
        }
    }

    private var title: String {
        switch action {
        case .rename: "Rename brief"
        case .add: "Add requirements"
        case .edit: "Edit requirement"
        case .question: "Question for the editor"
        case .adopt: "Account for this passage"
        default: "Requirement"
        }
    }

    private var button: String {
        switch action {
        case .question: return "Save question"
        case .adopt: return selected == nil ? "Add and link" : "Link passage"
        case .add: return "Add requirements"
        default: return "Save"
        }
    }

    var body: some View {
        BriefSheet(title: title, error: error, height: 442) {
            switch action {
            case .add:
                BriefRequirementList(lines: $wording, names: $name, named: $named)
            case .rename:
                TextField("Brief title", text: $wording).focused($focused).textFieldStyle(.roundedBorder)
            case .edit(let id):
                fields
                if reading.row(id)?.requirement.passage != nil {
                    BriefNotice("Editing the wording or delivery removes the existing link and check. Your saved question stays with this row.",
                                symbol: "exclamationmark.circle", color: .amber)
                }
            case .question(let id):
                if let item = reading.review.row(id) {
                    Text(verbatim: item.text).font(.headline).fixedSize(horizontal: false, vertical: true)
                    BriefTextArea(title: "Your question", help: "This is a private note. Daymark never sends it to anyone.",
                                  text: $wording, height: 148)
                    if item.question != nil {
                        Button("Remove saved question", role: .destructive) { submit(clear: true) }
                    }
                }
            case .adopt(let range):
                if let text = reading.text, let bounds = Range(range, in: text) {
                    Text(verbatim: String(text[bounds])).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                    let missing = reading.filtered(.missing)
                    if !missing.isEmpty {
                        Picker("Requirement", selection: $selected) {
                            Text("Add new requirement").tag(UUID?.none)
                            ForEach(missing) { option in
                                let item = option.requirement
                                let display = item.deliverable.isEmpty ? item.text : item.deliverable + " – " + item.text
                                Text(verbatim: display).tag(Optional(option.id))
                            }
                        }
                    }
                    if selected == nil { fields }
                    BriefNotice("Linking leaves the passage ready for your own check.")
                }
            default: EmptyView()
            }
        } actions: {
            Button(button) { submit(clear: false) }.buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(selected == nil && wording.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onAppear { focused = true }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Requirement").font(.callout.weight(.semibold))
            TextField("What should this cover?", text: $wording, axis: .vertical)
                .lineLimit(2...6).focused($focused).textFieldStyle(.roundedBorder)
            Text("Delivery name").font(.callout.weight(.semibold))
            TextField("Optional", text: $name).textFieldStyle(.roundedBorder)
        }
    }

    private func submit(clear: Bool) {
        do {
            let revision: BriefRevision
            var showAll = false
            switch action {
            case .add:
                guard !named || !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw DaymarkError("Enter a delivery name for each copy.")
                }
                revision = .add(try BriefReview.expand(wording, deliverables: named ? name : ""))
                showAll = true
            case .rename: revision = .rename(wording)
            case .edit(let id): revision = .edit(id, text: wording, deliverable: name)
            case .question(let id): revision = .question(id, text: clear ? "" : wording)
            case .adopt(let range):
                if let selected { revision = .link(selected, range: range) }
                else { revision = .adopt(BriefRequirement(text: wording, deliverable: name), range: range) }
            default: return
            }
            try model.briefService.revise(reading, revision)
            desk.sheet = nil
            model.reload()
            if showAll { model.showBrief(reading.id) }
        } catch { self.error = error.localizedDescription }
    }
}

struct BriefVerification: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading
    let row: BriefReading.Row
    @State private var note = ""
    @State private var error: String?

    var body: some View {
        BriefSheet(title: "Does this passage meet the requirement?", error: error, height: 486) {
            if let link = row.passage, let text = reading.quote(link) {
                if !row.requirement.deliverable.isEmpty {
                    InfoTag(row.requirement.deliverable, color: .writingInk)
                }
                Text(verbatim: row.requirement.text).font(.headline).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    TagFlow {
                        InfoTag(link.location, color: .writingInk)
                        InfoTag("Draft \(reading.review.draftNumber)", color: .mutedInk)
                    }
                    Text(verbatim: text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                BriefPassageWarnings(row: row)
                BriefTextArea(title: row.needsNote ? "Why does this exact passage qualify?" : "Review note (optional)",
                              help: "Your check applies to this version only. Your note stays private.",
                              text: $note, height: 64)
            }
        } actions: {
            Button("Mark checked") {
                do {
                    try model.briefService.revise(reading, .check(row.id, note: note))
                    desk.sheet = nil
                    model.reload()
                    model.toast("Requirement checked")
                } catch { self.error = error.localizedDescription }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(row.passage == nil || (row.needsNote && note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
    }
}

struct BriefRemoval: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: BriefDesk
    let reading: BriefReading
    let id: UUID?
    let unlink: Bool
    @State private var error: String?
    @State private var reviewed: [BriefVersion]?

    private var title: String { id == nil ? "Delete brief" : unlink ? "Unlink passage" : "Remove requirement" }

    var body: some View {
        BriefSheet(title: title + "?", error: error, height: 308) {
            if let id, let item = reading.review.row(id) {
                Text(verbatim: item.text).font(.headline).fixedSize(horizontal: false, vertical: true)
                BriefNotice(unlink ? "This removes the link and its personal check. The wording stays in the draft."
                            : "This also removes the saved question, passage link and check. Your draft stays in place.")
            } else {
                Text(verbatim: reading.review.title).font(.headline)
                BriefNotice("This deletes the brief, its requirements, any local draft, \(reviewed?.count ?? 0) saved versions, questions and checks. Writing room stays unchanged.")
            }
        } actions: {
            Button(title, role: .destructive) {
                do {
                    if let id {
                        try model.briefService.revise(reading, unlink ? .unlink(id) : .remove(id))
                    } else if let reviewed {
                        try model.briefService.delete(reading.review, versions: reviewed)
                    } else { return }
                    desk.sheet = nil
                    model.reload()
                    if id == nil { model.showBrief() }
                } catch { self.error = error.localizedDescription }
            }.disabled(id == nil && reviewed == nil)
        }
        .onAppear {
            if id == nil { reviewed = model.items(BriefVersion.self).filter { $0.brief == reading.id } }
        }
    }
}
