import SwiftUI
import DaymarkCore

struct ChoiceDraft: Identifiable {
    let id = UUID()
    var existing: WorkerChoice?
}

struct QuestionChoiceEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let draft: ChoiceDraft
    @State private var title = ""
    @State private var context = ""
    @State private var answers = ""
    @State private var project: UUID?
    @State private var error: String?
    @FocusState private var writing: Bool
    private var projects: [Project] { model.enabled(.projects) ? model.items(Project.self).filter { !$0.archived } : [] }

    init(_ draft: ChoiceDraft) {
        self.draft = draft
        if let saved = draft.existing {
            _title = State(initialValue: saved.title)
            _context = State(initialValue: saved.context)
            _answers = State(initialValue: saved.options.joined(separator: "\n"))
            _project = State(initialValue: saved.projectID)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(draft.existing == nil ? "New shared choice" : "Edit shared choice").font(.title3.weight(.semibold))
            TextField("Question, such as Finished page size?", text: $title)
                .controlSize(.large).focused($writing)
            TextField("Which edition, audience or deadline? (optional)", text: $context, axis: .vertical).lineLimit(1...3)
            HStack {
                Text("Eligible workers").foregroundStyle(.mutedInk)
                Spacer()
                Picker("Project", selection: $project) {
                    Text("Any opted-in worker").tag(nil as UUID?)
                    if let project, !projects.contains(where: { $0.id == project }) {
                        Text("Project unavailable").tag(Optional(project))
                    }
                    ForEach(projects) { item in Text(item.name).tag(Optional(item.id)) }
                }.labelsHidden().frame(maxWidth: 250, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Answers").font(.headline)
                    Spacer()
                    Text("2 to 8 choices, one per line").font(.callout).foregroundStyle(.mutedInk)
                }
                TextEditor(text: $answers).font(.system(size: 14)).scrollContentBackground(.hidden)
                    .padding(8).frame(minHeight: 83, maxHeight: 126)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.line))
                    .accessibilityLabel("Answers, one per line")
            }
            Text("Local CLI clients can read this choice and its options. Project selection limits which tasks can use it. Keep credentials and permissions out of this form.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).foregroundStyle(.coral).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save choice") { save() }.keyboardShortcut("s").buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 478, height: 453).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear { writing = true }
    }
    private func save() {
        let choice = WorkerChoice(revising: draft.existing, title: title, context: context,
                                  options: answers.split(whereSeparator: \.isNewline).map(String.init), projectID: project)
        do {
            try QuestionService(database: model.db).replace(draft.existing, with: choice)
            model.reload()
            model.toast("Shared choice saved")
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct QuestionChoiceCard: View {
    @EnvironmentObject private var model: Workspace
    let choice: WorkerChoice
    let selected: Bool
    let edit: () -> Void
    let remove: () -> Void
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(choice.title).font(.system(size: 15.5, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                Spacer()
                InfoTag(model.choiceProject(choice), symbol: "folder", color: .tide, dense: true).frame(maxWidth: 174, alignment: .trailing)
                IconButton("Edit this choice", "pencil", action: edit)
                IconButton("Remove this choice", "trash", action: remove)
            }
            if !choice.context.isEmpty {
                Text(choice.context).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            TagFlow(gap: 6) {
                ForEach(choice.options, id: \.self) { value in InfoTag(value, color: .brand) }
            }
            Divider()
            Button {
                expanded.toggle()
            } label: {
                Label(expanded ? "Hide worker details" : "Show worker details", systemImage: expanded ? "chevron.up" : "chevron.down")
            }.buttonStyle(.plain).foregroundStyle(.brand)
            if expanded {
                Text("Give a trusted worker this exact ID and revision. Edits create a fresh revision.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Text("--choice \(choice.id.uuidString) --revision \(choice.revision.uuidString)")
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.panel().overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(selected ? Color.brand.opacity(0.6) : .clear, lineWidth: 1.5))
    }
}
